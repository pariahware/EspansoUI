import AppKit
import EspansoKit
import Foundation
import Observation
import SwiftUI

/// One file in Espanso's `match` folder, shown as a group in the sidebar.
@Observable
final class GroupDocument: Identifiable {
    let id = UUID()
    var url: URL
    var relativePath: String
    /// The file as edited in the UI. May contain snippets without an abbreviation, which are
    /// held back from disk until they get one.
    var file: MatchFile
    /// The file as last read from or written to disk.
    var savedFile: MatchFile
    /// Set when the file could not be parsed. The group is then read-only.
    var loadError: String?
    /// Set when the last save failed.
    var saveError: String?
    var diskModificationDate: Date?
    /// The file changed on disk while it had unsaved edits. Autosave pauses until resolved.
    var changedOnDisk = false
    /// While an abbreviation is being typed, the value it had before is what gets saved, so
    /// Espanso never sees half-typed triggers.
    var heldAbbreviation: HeldAbbreviation?

    struct HeldAbbreviation {
        let snippetID: Snippet.ID
        var triggers: [String]
        var regex: String?
    }

    init(url: URL, relativePath: String, file: MatchFile, loadError: String? = nil, modificationDate: Date?) {
        self.url = url
        self.relativePath = relativePath
        self.file = file
        self.savedFile = file
        self.loadError = loadError
        self.diskModificationDate = modificationDate
    }

    /// The file name without its extension, including any subfolder (for example `packages/foo/package`).
    var name: String {
        (relativePath as NSString).deletingPathExtension
    }

    /// The file as it will be written: snippets without an abbreviation are left out because
    /// Espanso rejects them.
    var writableFile: MatchFile {
        var copy = file
        if let held = heldAbbreviation, let index = copy.matches.firstIndex(where: { $0.id == held.snippetID }) {
            copy.matches[index].triggers = held.triggers
            copy.matches[index].regex = held.regex
        }
        copy.matches.removeAll { $0.primaryAbbreviation.isEmpty }
        return copy
    }

    var incompleteSnippets: [Snippet] {
        file.matches.filter { $0.primaryAbbreviation.isEmpty }
    }

    /// Goes up whenever `file` is replaced from outside the editor without an undo step for it,
    /// so the editor knows its typing undo steps no longer fit the text.
    var reloadCount = 0

    var isDirty: Bool { loadError == nil && !writableFile.hasSameContent(as: savedFile) }
    var isReadOnly: Bool { loadError != nil }

    func index(of snippetID: Snippet.ID) -> Int? {
        file.matches.firstIndex { $0.id == snippetID }
    }
}

enum SidebarItem: Hashable {
    case group(GroupDocument.ID)
    case snippet(group: GroupDocument.ID, snippet: Snippet.ID)

    var groupID: GroupDocument.ID {
        switch self {
        case .group(let id), .snippet(let id, _): id
        }
    }
}

struct DuplicateTrigger: Identifiable, Hashable {
    let trigger: String
    let locations: [String]
    var id: String { trigger }
}

/// The app's state: every match file in the Espanso folder, the selection and the filter.
///
/// Changes are saved automatically shortly after each edit, when the app moves to the
/// background, and when it quits. Every structural change registers with the window's
/// undo manager.
@MainActor
@Observable
final class LibraryModel {
    nonisolated static let directoryDefaultsKey = "espansoDirectory"
    nonisolated static let backupDefaultsKey = "backUpBeforeSaving"
    nonisolated static let groupColorsDefaultsKey = "groupColors"

    private(set) var groups: [GroupDocument] = []
    var selection: SidebarItem?
    var expandedGroups: Set<GroupDocument.ID> = []
    var filterText = ""
    var alert: AlertMessage?
    /// A snippet whose abbreviation field should take focus (set after creating a snippet).
    var snippetToFocus: Snippet.ID?
    /// A group waiting for the user to confirm its deletion.
    var groupPendingDeletion: GroupDocument?
    /// A group being renamed in place in the sidebar.
    var renamingGroupID: GroupDocument.ID?
    /// Badge color index for each group, keyed by relative path. Saved so colors stay put.
    private(set) var colorAssignments: [String: Int] = [:]
    private(set) var matchDirectoryExists = true

    /// The window's undo manager, set by the main view.
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?

    var espansoDirectory: URL {
        if let path = UserDefaults.standard.string(forKey: Self.directoryDefaultsKey), !path.isEmpty {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        return MatchFileStore.defaultEspansoDirectory
    }

    var matchDirectory: URL { MatchFileStore.matchDirectory(in: espansoDirectory) }

    private var backupDirectory: URL? {
        let enabled = UserDefaults.standard.object(forKey: Self.backupDefaultsKey) as? Bool ?? true
        return enabled ? MatchFileStore.defaultBackupDirectory : nil
    }

    init() {
        colorAssignments = UserDefaults.standard.dictionary(forKey: Self.groupColorsDefaultsKey) as? [String: Int] ?? [:]
        reloadAll()
        #if DEBUG
        // For screenshots and manual testing: `-selectTrigger ":date"` selects that snippet at launch.
        if let trigger = UserDefaults.standard.string(forKey: "selectTrigger") {
            for group in groups {
                if let snippet = group.file.matches.first(where: { $0.triggers.contains(trigger) }) {
                    expandedGroups.insert(group.id)
                    selection = .snippet(group: group.id, snippet: snippet.id)
                }
            }
        }
        #endif
    }

    // MARK: Lookup

    func group(_ id: GroupDocument.ID?) -> GroupDocument? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }

    var selectedGroup: GroupDocument? { group(selection?.groupID) }

    var hasUnsavedChanges: Bool { groups.contains { $0.isDirty } }

    /// Groups and snippets that match the filter. Every group is returned when there is no filter.
    func visibleSnippets(in group: GroupDocument) -> [Snippet] {
        let query = filterText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return group.file.matches }
        return group.file.matches.filter { snippet in
            snippet.displayName.localizedCaseInsensitiveContains(query)
                || snippet.triggers.contains { $0.localizedCaseInsensitiveContains(query) }
                || (snippet.regex?.localizedCaseInsensitiveContains(query) ?? false)
                || snippet.content.localizedCaseInsensitiveContains(query)
        }
    }

    var isFiltering: Bool { !filterText.trimmingCharacters(in: .whitespaces).isEmpty }

    var visibleGroups: [GroupDocument] {
        guard isFiltering else { return groups }
        let query = filterText.trimmingCharacters(in: .whitespaces)
        return groups.filter { !visibleSnippets(in: $0).isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    func isExpanded(_ group: GroupDocument) -> Bool {
        isFiltering || expandedGroups.contains(group.id)
    }

    /// Abbreviations defined more than once across all groups. Espanso picks one unpredictably.
    var duplicateTriggers: [DuplicateTrigger] {
        var locations: [String: [String]] = [:]
        for group in groups {
            // Saved abbreviations only, so typing doesn't flag duplicates halfway through.
            for snippet in group.writableFile.matches {
                for trigger in Set(snippet.triggers) where !trigger.isEmpty {
                    locations[trigger, default: []].append("\(group.name) › \(snippet.displayName)")
                }
            }
        }
        return locations
            .filter { $0.value.count > 1 }
            .map { DuplicateTrigger(trigger: $0.key, locations: $0.value) }
            .sorted { $0.trigger < $1.trigger }
    }

    var groupsWithErrors: [GroupDocument] { groups.filter { $0.loadError != nil || $0.saveError != nil } }
    var groupsWithConflicts: [GroupDocument] { groups.filter { $0.changedOnDisk } }
    var groupsWithIncompleteSnippets: [GroupDocument] { groups.filter { !$0.incompleteSnippets.isEmpty } }

    var warningCount: Int {
        duplicateTriggers.count + groupsWithErrors.count + groupsWithConflicts.count
            + groupsWithIncompleteSnippets.reduce(0) { $0 + $1.incompleteSnippets.count }
    }

    // MARK: Loading

    /// Rescans the match folder. Groups with unsaved changes are kept as they are; other groups
    /// are reloaded if their file changed on disk.
    func reloadAll(discardingChanges: Bool = false) {
        let directory = matchDirectory
        var isDirectory: ObjCBool = false
        matchDirectoryExists = FileManager.default.fileExists(atPath: directory.path(percentEncoded: false), isDirectory: &isDirectory)
            && isDirectory.boolValue

        let urls = MatchFileStore.matchFileURLs(in: directory)
        var updated: [GroupDocument] = []
        for url in urls {
            let relativePath = MatchFileStore.relativePath(of: url, in: directory)
            let modificationDate = MatchFileStore.modificationDate(of: url)
            if let existing = groups.first(where: { $0.relativePath == relativePath }) {
                if existing.diskModificationDate != modificationDate {
                    if existing.isDirty && !discardingChanges {
                        existing.changedOnDisk = true
                    } else {
                        load(url, into: existing)
                    }
                } else if discardingChanges {
                    existing.file = existing.savedFile
                    existing.reloadCount += 1
                }
                updated.append(existing)
            } else {
                updated.append(loadGroup(url, relativePath: relativePath))
            }
        }
        // Keep groups whose file vanished but that still have unsaved edits; saving recreates them.
        if !discardingChanges {
            for group in groups where group.isDirty && !updated.contains(where: { $0 === group }) {
                updated.append(group)
            }
        }
        groups = updated
        assignColors()
        fixSelection()
    }

    // MARK: Colors

    func colorIndex(for group: GroupDocument) -> Int {
        colorAssignments[group.relativePath] ?? 0
    }

    /// Gives each group without a color the least-used color that differs from the group above it.
    private func assignColors() {
        var usage = [Int](repeating: 0, count: GroupColor.palette.count)
        for group in groups {
            if let index = colorAssignments[group.relativePath], usage.indices.contains(index) { usage[index] += 1 }
        }
        var previous: Int?
        var changed = false
        for group in groups {
            if let index = colorAssignments[group.relativePath], usage.indices.contains(index) {
                previous = index
                continue
            }
            let candidates = usage.indices.filter { $0 != previous }
            let choice = candidates.min { usage[$0] < usage[$1] || (usage[$0] == usage[$1] && $0 < $1) } ?? 0
            colorAssignments[group.relativePath] = choice
            usage[choice] += 1
            previous = choice
            changed = true
        }
        if changed { saveColorAssignments() }
    }

    private func saveColorAssignments() {
        UserDefaults.standard.set(colorAssignments, forKey: Self.groupColorsDefaultsKey)
    }

    private func loadGroup(_ url: URL, relativePath: String) -> GroupDocument {
        let group = GroupDocument(url: url, relativePath: relativePath, file: MatchFile(), modificationDate: nil)
        load(url, into: group)
        return group
    }

    private func load(_ url: URL, into group: GroupDocument) {
        group.diskModificationDate = MatchFileStore.modificationDate(of: url)
        group.changedOnDisk = false
        group.saveError = nil
        group.heldAbbreviation = nil
        group.reloadCount += 1
        do {
            var file = try MatchFileStore.load(url)
            // Keep snippet identities stable across reloads so the selection survives.
            for index in file.matches.indices where index < group.file.matches.count {
                file.matches[index].id = group.file.matches[index].id
            }
            group.file = file
            group.savedFile = file
            group.loadError = nil
        } catch {
            group.file = MatchFile()
            group.savedFile = MatchFile()
            group.loadError = error.localizedDescription
        }
    }

    private func fixSelection() {
        switch selection {
        case .group(let groupID):
            if group(groupID) == nil { selection = nil }
        case .snippet(let groupID, let snippetID):
            if let group = group(groupID) {
                if group.index(of: snippetID) == nil { selection = .group(groupID) }
            } else {
                selection = nil
            }
        case nil:
            break
        }
    }

    // MARK: Saving

    /// Call after any change to a group's snippets. Saves about a second after the last edit.
    func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveAll()
        }
    }

    /// Saves every group with unsaved changes. Returns false if something could not be saved.
    /// Autosave leaves abbreviations that are still being typed at their previous value; pass
    /// `committingAbbreviations` when the user explicitly saves, switches apps or quits.
    @discardableResult
    func saveAll(committingAbbreviations: Bool = false) -> Bool {
        autosaveTask?.cancel()
        if committingAbbreviations { commitAbbreviationEdits() }
        var success = true
        for group in groups where group.isDirty {
            success = save(group) && success
        }
        return success
    }

    /// Writes the group's file. A file that another app changed since it was loaded is not
    /// overwritten unless `overwritingExternalChanges` is true; the group is marked instead.
    @discardableResult
    func save(_ group: GroupDocument, overwritingExternalChanges: Bool = false) -> Bool {
        guard group.isDirty else { return true }

        let currentDate = MatchFileStore.modificationDate(of: group.url)
        let changedElsewhere = group.changedOnDisk || (currentDate != nil && currentDate != group.diskModificationDate)
        if changedElsewhere && !overwritingExternalChanges {
            group.changedOnDisk = true
            return false
        }

        let writable = group.writableFile
        do {
            group.diskModificationDate = try MatchFileStore.save(
                writable, to: group.url, backupDirectory: backupDirectory, relativePath: group.relativePath
            )
            group.savedFile = writable
            group.changedOnDisk = false
            group.saveError = nil
            return true
        } catch {
            // Report each distinct failure once instead of on every autosave.
            if group.saveError != error.localizedDescription {
                group.saveError = error.localizedDescription
                alert = AlertMessage(title: "“\(group.name)” couldn’t be saved", message: error.localizedDescription)
            }
            return false
        }
    }

    /// Resolves a conflict by replacing the file on disk with the version shown in the app.
    func keepMyVersion(of group: GroupDocument) {
        save(group, overwritingExternalChanges: true)
    }

    /// Resolves a conflict by discarding in-app edits and loading the file from disk.
    func useVersionOnDisk(of group: GroupDocument) {
        recordUndo(group, "Use Version on Disk")
        load(group.url, into: group)
        fixSelection()
    }

    // MARK: Abbreviation editing

    /// Call when an abbreviation field gains focus. Until `endEditingAbbreviation(in:)`, saves
    /// keep the snippet's previous abbreviation.
    func beginEditingAbbreviation(_ snippetID: Snippet.ID, in group: GroupDocument) {
        guard group.heldAbbreviation?.snippetID != snippetID, let index = group.index(of: snippetID) else { return }
        let snippet = group.file.matches[index]
        group.heldAbbreviation = .init(snippetID: snippetID, triggers: snippet.triggers, regex: snippet.regex)
    }

    /// Call when the abbreviation field loses focus or is submitted. Saves the typed value.
    func endEditingAbbreviation(in group: GroupDocument) {
        guard group.heldAbbreviation != nil else { return }
        group.heldAbbreviation = nil
        scheduleAutosave()
    }

    /// Makes the abbreviations currently being typed the ones that get saved, while keeping
    /// later typing held back.
    func commitAbbreviationEdits() {
        for group in groups {
            guard let held = group.heldAbbreviation, let index = group.index(of: held.snippetID) else { continue }
            let snippet = group.file.matches[index]
            group.heldAbbreviation = .init(snippetID: held.snippetID, triggers: snippet.triggers, regex: snippet.regex)
        }
    }

    // MARK: Undo

    /// Records the group's current snippets so the next change can be undone.
    func recordUndo(_ group: GroupDocument, _ actionName: String) {
        let snapshot = group.file
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.restore(group, to: snapshot, actionName: actionName)
            }
        }
        undoManager?.setActionName(actionName)
    }

    private func restore(_ group: GroupDocument, to snapshot: MatchFile, actionName: String) {
        recordUndo(group, actionName) // Registers the redo.
        group.file = snapshot
        fixSelection()
        scheduleAutosave()
    }

    /// Applies a change to one snippet as a single undoable action.
    func edit(_ snippetID: Snippet.ID, in group: GroupDocument, actionName: String, _ change: (inout Snippet) -> Void) {
        guard let index = group.index(of: snippetID) else { return }
        recordUndo(group, actionName)
        change(&group.file.matches[index])
        scheduleAutosave()
    }

    // MARK: Snippets

    /// Adds a snippet to the selected group (or the first group) and selects it.
    func newSnippet(in targetGroup: GroupDocument? = nil) {
        guard let group = targetGroup ?? selectedGroup ?? groups.first(where: { !$0.isReadOnly }) ?? createGroup(named: "base"),
              !group.isReadOnly
        else { return }
        recordUndo(group, "New Snippet")
        let snippet = Snippet(trigger: "", content: "")
        if case .snippet(let groupID, let snippetID)? = selection, groupID == group.id, let index = group.index(of: snippetID) {
            group.file.matches.insert(snippet, at: index + 1)
        } else {
            group.file.matches.append(snippet)
        }
        filterText = ""
        expandedGroups.insert(group.id)
        selection = .snippet(group: group.id, snippet: snippet.id)
        snippetToFocus = snippet.id
    }

    func duplicate(_ snippetID: Snippet.ID, in group: GroupDocument) {
        guard let index = group.index(of: snippetID) else { return }
        recordUndo(group, "Duplicate Snippet")
        var copy = group.file.matches[index]
        copy.id = UUID()
        copy.leadingComments = []
        if let label = copy.label, !label.isEmpty { copy.label = label + " copy" }
        group.file.matches.insert(copy, at: index + 1)
        selection = .snippet(group: group.id, snippet: copy.id)
        snippetToFocus = copy.id
        scheduleAutosave()
    }

    func delete(_ snippetID: Snippet.ID, in group: GroupDocument) {
        guard !group.isReadOnly, let index = group.index(of: snippetID) else { return }
        recordUndo(group, "Delete Snippet")
        let removed = group.file.matches.remove(at: index)
        // Keep section comments by handing them to the next snippet.
        if !removed.leadingComments.isEmpty, index < group.file.matches.count {
            group.file.matches[index].leadingComments = removed.leadingComments + group.file.matches[index].leadingComments
        }
        if group.file.matches.isEmpty {
            selection = .group(group.id)
        } else {
            let next = group.file.matches[min(index, group.file.matches.count - 1)]
            selection = .snippet(group: group.id, snippet: next.id)
        }
        scheduleAutosave()
    }

    /// Moves a snippet to another group, at `position` or at the end.
    func move(_ snippetID: Snippet.ID, from source: GroupDocument, to destination: GroupDocument, at position: Int? = nil) {
        guard source !== destination, !destination.isReadOnly, !source.isReadOnly,
              let index = source.index(of: snippetID) else { return }
        recordUndo(source, "Move Snippet")
        recordUndo(destination, "Move Snippet")
        if source.heldAbbreviation?.snippetID == snippetID { source.heldAbbreviation = nil }
        var snippet = source.file.matches.remove(at: index)
        snippet.leadingComments = []
        let insertAt = min(max(position ?? destination.file.matches.count, 0), destination.file.matches.count)
        destination.file.matches.insert(snippet, at: insertAt)
        expandedGroups.insert(destination.id)
        selection = .snippet(group: destination.id, snippet: snippet.id)
        scheduleAutosave()
    }

    func moveSnippets(in group: GroupDocument, from offsets: IndexSet, to destination: Int) {
        recordUndo(group, "Reorder Snippets")
        group.file.matches.move(fromOffsets: offsets, toOffset: destination)
        scheduleAutosave()
    }

    /// A binding for direct edits such as typing. Typing is undone by the text field itself,
    /// so these edits are not recorded here; use `edit(_:in:actionName:_:)` for other changes.
    func binding(for snippetID: Snippet.ID, in group: GroupDocument) -> Binding<Snippet>? {
        guard let index = group.index(of: snippetID) else { return nil }
        var cached = group.file.matches[index]
        return Binding(
            get: {
                if let index = group.index(of: snippetID) { cached = group.file.matches[index] }
                return cached
            },
            set: { [weak self] newValue in
                guard let index = group.index(of: snippetID), group.file.matches[index] != newValue else { return }
                group.file.matches[index] = newValue
                self?.scheduleAutosave()
            }
        )
    }

    // MARK: Groups

    /// Creates a new, empty match file and returns its group.
    @discardableResult
    func createGroup(named requestedName: String) -> GroupDocument? {
        let sanitized = MatchFileStore.sanitizedFileName(requestedName)
        let baseName = sanitized.isEmpty ? "New Group" : sanitized
        var name = baseName
        var counter = 2
        while FileManager.default.fileExists(atPath: matchDirectory.appending(path: name + ".yml").path(percentEncoded: false))
                || groups.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(baseName) \(counter)"
            counter += 1
        }
        let url = matchDirectory.appending(path: name + ".yml")
        do {
            var file = MatchFile()
            file.headerLines = ["# Created with EspansoUI"]
            try MatchFileStore.save(file, to: url, backupDirectory: nil, relativePath: name + ".yml")
            reloadAll()
            guard let group = groups.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) else { return nil }
            selection = .group(group.id)
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.delete(group) }
            }
            undoManager?.setActionName("New Group")
            return group
        } catch {
            alert = AlertMessage(title: "The group couldn’t be created", message: error.localizedDescription)
            return nil
        }
    }

    func newGroup() {
        if let group = createGroup(named: "New Group") {
            expandedGroups.insert(group.id)
            renamingGroupID = group.id
        }
    }

    func rename(_ group: GroupDocument, to newName: String) {
        let cleaned = MatchFileStore.sanitizedFileName(newName)
        let oldName = (group.url.lastPathComponent as NSString).deletingPathExtension
        guard !cleaned.isEmpty, cleaned != oldName else { return }
        let destination = group.url.deletingLastPathComponent().appending(path: cleaned + "." + group.url.pathExtension)
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false))
            && cleaned.caseInsensitiveCompare(oldName) != .orderedSame {
            alert = AlertMessage(title: "A group named “\(cleaned)” already exists.", message: "Choose a different name.")
            return
        }
        do {
            try FileManager.default.moveItem(at: group.url, to: destination)
            let oldPath = group.relativePath
            group.url = destination
            group.relativePath = MatchFileStore.relativePath(of: destination, in: matchDirectory)
            if let color = colorAssignments.removeValue(forKey: oldPath) {
                colorAssignments[group.relativePath] = color
                saveColorAssignments()
            }
            group.diskModificationDate = MatchFileStore.modificationDate(of: destination)
            groups.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.rename(group, to: oldName) }
            }
            undoManager?.setActionName("Rename Group")
        } catch {
            alert = AlertMessage(title: "The group couldn’t be renamed", message: error.localizedDescription)
        }
    }

    /// Moves the group's file to the Trash. Undo writes it back.
    func delete(_ group: GroupDocument) {
        do {
            if FileManager.default.fileExists(atPath: group.url.path(percentEncoded: false)) {
                if let backupDirectory {
                    try MatchFileStore.backup(group.url, relativePath: group.relativePath, to: backupDirectory)
                }
                try FileManager.default.trashItem(at: group.url, resultingItemURL: nil)
            }
            groups.removeAll { $0 === group }
            fixSelection()
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.restoreDeleted(group) }
            }
            undoManager?.setActionName("Delete Group")
        } catch {
            alert = AlertMessage(title: "“\(group.name)” couldn’t be deleted", message: error.localizedDescription)
        }
    }

    private func restoreDeleted(_ group: GroupDocument) {
        do {
            if !FileManager.default.fileExists(atPath: group.url.path(percentEncoded: false)) {
                try MatchFileStore.save(group.writableFile, to: group.url, backupDirectory: nil, relativePath: group.relativePath)
            }
            group.savedFile = group.writableFile
            group.diskModificationDate = MatchFileStore.modificationDate(of: group.url)
            groups.append(group)
            groups.sort { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
            selection = .group(group.id)
            undoManager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.delete(group) }
            }
            undoManager?.setActionName("Delete Group")
        } catch {
            alert = AlertMessage(title: "“\(group.name)” couldn’t be restored", message: error.localizedDescription)
        }
    }

    // MARK: Folder

    /// Asks for Espanso's config folder and switches to it.
    func chooseEspansoFolder() {
        saveAll()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = espansoDirectory
        panel.message = "Choose Espanso’s config folder (the one that contains “match”)."
        if panel.runModal() == .OK, let url = panel.url {
            UserDefaults.standard.set(url.path(percentEncoded: false), forKey: Self.directoryDefaultsKey)
            selection = nil
            undoManager?.removeAllActions()
            reloadAll(discardingChanges: true)
        }
    }

    func useDefaultEspansoFolder() {
        saveAll()
        UserDefaults.standard.removeObject(forKey: Self.directoryDefaultsKey)
        selection = nil
        undoManager?.removeAllActions()
        reloadAll(discardingChanges: true)
    }

    // MARK: Finder

    func revealInFinder(_ group: GroupDocument?) {
        if let group {
            NSWorkspace.shared.activateFileViewerSelecting([group.url])
        } else {
            NSWorkspace.shared.open(matchDirectory)
        }
    }
}

/// Badge fills chosen so white text has at least 4.5:1 contrast in light and dark mode.
enum GroupColor {
    static let palette: [Color] = [
        Color(red: 0x2F / 255, green: 0x5F / 255, blue: 0xB3 / 255), // blue, 6.2:1
        Color(red: 0x1F / 255, green: 0x7A / 255, blue: 0x75 / 255), // teal, 5.1:1
        Color(red: 0xA0 / 255, green: 0x52 / 255, blue: 0x2D / 255), // sienna, 5.7:1
        Color(red: 0x7B / 255, green: 0x3F / 255, blue: 0xB5 / 255), // purple, 6.5:1
        Color(red: 0x2E / 255, green: 0x7D / 255, blue: 0x32 / 255), // green, 5.1:1
        Color(red: 0xB2 / 255, green: 0x3A / 255, blue: 0x48 / 255), // red, 5.9:1
        Color(red: 0x5A / 255, green: 0x62 / 255, blue: 0x70 / 255), // slate, 6.2:1
        Color(red: 0xA8 / 255, green: 0x32 / 255, blue: 0x6E / 255), // magenta, 6.3:1
    ]
}

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
