import EspansoKit
import SwiftUI
import UniformTypeIdentifiers

/// What a dragged snippet row carries: its group and snippet IDs.
private enum SnippetDrag {
    static let prefix = "espansoui-snippet:"

    static func payload(group: GroupDocument.ID, snippet: Snippet.ID) -> String {
        "\(prefix)\(group.uuidString):\(snippet.uuidString)"
    }

    static func parse(_ string: String) -> (group: UUID, snippet: UUID)? {
        guard string.hasPrefix(prefix) else { return nil }
        let parts = string.dropFirst(prefix.count).split(separator: ":")
        guard parts.count == 2, let group = UUID(uuidString: String(parts[0])), let snippet = UUID(uuidString: String(parts[1])) else { return nil }
        return (group, snippet)
    }
}

struct SidebarView: View {
    @Environment(LibraryModel.self) private var model
    @State private var showingWarnings = false
    @FocusState private var listFocused: Bool

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            ForEach(model.visibleGroups) { group in
                GroupSection(group: group)
            }
        }
        .listStyle(.sidebar)
        // Start with keyboard focus in the list, as Finder and Mail do, rather than on the
        // first control in the editor.
        .focused($listFocused)
        .onAppear { listFocused = true }
        .onDeleteCommand { deleteSelection() }
        .onKeyPress(.return) {
            // Return renames the selected group, as in Finder.
            guard model.renamingGroupID == nil, case .group(let groupID)? = model.selection,
                  model.group(groupID)?.relativePath.contains("/") == false else { return .ignored }
            model.renamingGroupID = groupID
            return .handled
        }
        .overlay {
            if model.groups.isEmpty {
                emptyState
            } else if model.visibleGroups.isEmpty {
                ContentUnavailableView.search(text: model.filterText)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
    }

    @ViewBuilder private var emptyState: some View {
        if model.matchDirectoryExists {
            ContentUnavailableView {
                Label("No Groups", systemImage: "folder")
            } description: {
                Text("Add a group to start creating snippets.")
            } actions: {
                Button("New Group") { model.newGroup() }
            }
        } else {
            ContentUnavailableView {
                Label("Espanso Folder Not Found", systemImage: "folder.badge.questionmark")
            } description: {
                Text("Espanso’s match folder wasn’t found at \(model.matchDirectory.path(percentEncoded: false)).")
            } actions: {
                Button("Choose Folder…") { model.chooseEspansoFolder() }
                SettingsLink { Text("Open Settings") }
            }
        }
    }

    private func deleteSelection() {
        switch model.selection {
        case .snippet(let groupID, let snippetID):
            if let group = model.group(groupID) { model.delete(snippetID, in: group) }
        case .group(let groupID):
            model.groupPendingDeletion = model.group(groupID)
        case nil:
            break
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 2) {
                Menu {
                    Button("New Snippet") { model.newSnippet() }
                    Button("New Group") { model.newGroup() }
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add a snippet or group")
                .accessibilityLabel("Add")

                Menu {
                    Button("Save Now") { model.saveAll(committingAbbreviations: true) }
                    if let group = model.selectedGroup {
                        Button("Show “\(group.name)” in Finder") { model.revealInFinder(group) }
                    }
                    Divider()
                    Button("Reload from Disk") { model.reloadAll() }
                    Button("Open Espanso Match Folder") { model.revealInFinder(nil) }
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Actions")
                .accessibilityLabel("Actions")

                Spacer()

                if model.warningCount > 0 {
                    Button {
                        showingWarnings = true
                    } label: {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .imageScale(.large)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .help(model.warningCount == 1 ? "1 problem" : "\(model.warningCount) problems")
                    .accessibilityLabel(model.warningCount == 1 ? "1 problem" : "\(model.warningCount) problems")
                    .popover(isPresented: $showingWarnings, arrowEdge: .top) {
                        WarningsView()
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
        }
        .background(.bar)
    }
}

private struct GroupSection: View {
    @Environment(LibraryModel.self) private var model
    let group: GroupDocument

    var body: some View {
        DisclosureGroup(isExpanded: expandedBinding) {
            if group.file.matches.isEmpty && !model.isFiltering && !group.isReadOnly {
                HStack {
                    Text("No snippets yet")
                    Button("New Snippet") { model.newSnippet(in: group) }
                        .buttonStyle(.link)
                }
                .font(.callout)
                .selectionDisabled()
            }
            ForEach(model.visibleSnippets(in: group)) { snippet in
                SnippetRow(snippet: snippet, color: color)
                    .tag(SidebarItem.snippet(group: group.id, snippet: snippet.id))
                    .contextMenu { snippetMenu(snippet) }
                    .itemProvider {
                        NSItemProvider(object: SnippetDrag.payload(group: group.id, snippet: snippet.id) as NSString)
                    }
            }
            .onMove(perform: model.isFiltering || group.isReadOnly ? nil : { offsets, destination in
                model.moveSnippets(in: group, from: offsets, to: destination)
            })
            .onInsert(of: [.plainText]) { index, providers in
                receive(providers, at: model.isFiltering ? nil : index)
            }
        } label: {
            GroupRow(group: group, color: color)
                .contextMenu { groupMenu }
                .dropDestination(for: String.self) { items, _ in
                    var moved = false
                    for item in items {
                        if let ids = SnippetDrag.parse(item), let source = model.group(ids.group) {
                            model.move(ids.snippet, from: source, to: group)
                            moved = true
                        }
                    }
                    return moved
                }
        }
        .tag(SidebarItem.group(group.id))
    }

    private var color: Color {
        GroupColor.palette[model.colorIndex(for: group) % GroupColor.palette.count]
    }

    /// Handles snippets dropped between rows of this group.
    private func receive(_ providers: [NSItemProvider], at index: Int?) {
        for provider in providers {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let string = object as? String, let ids = SnippetDrag.parse(string) else { return }
                Task { @MainActor in
                    guard let source = model.group(ids.group) else { return }
                    model.move(ids.snippet, from: source, to: group, at: index)
                }
            }
        }
    }

    private var expandedBinding: Binding<Bool> {
        Binding(
            get: { model.isExpanded(group) },
            set: { expanded in
                if expanded { model.expandedGroups.insert(group.id) } else { model.expandedGroups.remove(group.id) }
            }
        )
    }

    @ViewBuilder private var groupMenu: some View {
        Button("New Snippet") { model.newSnippet(in: group) }
            .disabled(group.isReadOnly)
        Button("Rename") {
            model.selection = .group(group.id)
            model.renamingGroupID = group.id
        }
        .disabled(group.relativePath.contains("/"))
        Button("Show in Finder") { model.revealInFinder(group) }
        if group.changedOnDisk {
            Divider()
            Button("Keep My Version") { model.keepMyVersion(of: group) }
            Button("Use Version on Disk") { model.useVersionOnDisk(of: group) }
        }
        Divider()
        Button("Delete Group…", role: .destructive) { model.groupPendingDeletion = group }
    }

    @ViewBuilder private func snippetMenu(_ snippet: Snippet) -> some View {
        Button("Duplicate") { model.duplicate(snippet.id, in: group) }
            .disabled(group.isReadOnly)
        Menu("Move To") {
            ForEach(model.groups.filter { $0 !== group && !$0.isReadOnly }) { destination in
                Button(destination.name) { model.move(snippet.id, from: group, to: destination) }
            }
        }
        .disabled(group.isReadOnly)
        Divider()
        Button("Delete", role: .destructive) { model.delete(snippet.id, in: group) }
            .disabled(group.isReadOnly)
    }
}

private struct GroupRow: View {
    @Environment(LibraryModel.self) private var model
    let group: GroupDocument
    let color: Color
    @State private var draftName = ""
    @FocusState private var nameFieldFocused: Bool

    private var isRenaming: Bool { model.renamingGroupID == group.id }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: group.isReadOnly ? "exclamationmark.triangle.fill" : "folder")
                .foregroundStyle(group.isReadOnly ? AnyShapeStyle(.orange) : AnyShapeStyle(color))
            if isRenaming {
                TextField("Group name", text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFieldFocused)
                    .onAppear {
                        draftName = (group.url.lastPathComponent as NSString).deletingPathExtension
                        nameFieldFocused = true
                    }
                    .onSubmit(finishRenaming)
                    .onExitCommand { model.renamingGroupID = nil }
                    .onChange(of: nameFieldFocused) { if !nameFieldFocused { finishRenaming() } }
            } else {
                Text(group.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if group.isDirty {
                Circle()
                    .fill(.secondary)
                    .frame(width: 6, height: 6)
                    .help("Saving…")
            }
            Spacer(minLength: 4)
            if group.changedOnDisk {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.orange)
                    .help("Changed by another app. Choose which version to keep.")
            }
            Text(group.file.matches.count, format: .number)
                .font(.caption)
                .monospacedDigit()
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if !group.relativePath.contains("/") { model.renamingGroupID = group.id }
        })
        .accessibilityElement(children: isRenaming ? .contain : .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityAction(named: "Rename") { model.renamingGroupID = group.id }
    }

    private func finishRenaming() {
        guard isRenaming else { return }
        model.renamingGroupID = nil
        model.rename(group, to: draftName)
    }

    private var accessibilityDescription: String {
        var parts = [group.name, group.file.matches.count == 1 ? "1 snippet" : "\(group.file.matches.count) snippets"]
        if group.isReadOnly { parts.append("couldn’t be read") }
        if group.changedOnDisk { parts.append("changed by another app") }
        if group.isDirty { parts.append("unsaved changes") }
        return parts.joined(separator: ", ")
    }
}

private struct SnippetRow: View {
    let snippet: Snippet
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(snippet.displayName)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            AbbreviationBadge(snippet: snippet, color: color)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AbbreviationBadge: View {
    let snippet: Snippet
    let color: Color

    var body: some View {
        if snippet.primaryAbbreviation.isEmpty {
            Label("No abbreviation", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.orange))
                .help("Not saved until it has an abbreviation")
                .accessibilityLabel("No abbreviation, not saved")
        } else {
            let isRegex = snippet.triggerKind == .regex
            let text = snippet.primaryAbbreviation
            HStack(spacing: 3) {
                if isRegex {
                    Text("re")
                        .font(.caption2.weight(.heavy))
                }
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if snippet.triggers.count > 1 {
                    Text("+\(snippet.triggers.count - 1)")
                        .font(.caption2.weight(.semibold))
                }
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(Capsule().fill(color))
            .frame(maxWidth: 140, alignment: .trailing)
            .fixedSize(horizontal: false, vertical: true)
            .help(isRegex ? "Regex trigger: \(text)" : snippet.triggers.joined(separator: "  "))
            .accessibilityLabel(isRegex ? "Regex \(text)" : "Abbreviation \(snippet.triggers.joined(separator: ", "))")
        }
    }
}

private struct WarningsView: View {
    @Environment(LibraryModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !model.groupsWithConflicts.isEmpty {
                    Text("Changed by Another App").font(.headline)
                    Text("These groups aren’t being saved until you choose which version to keep.")
                        .font(.callout)
                    ForEach(model.groupsWithConflicts) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.relativePath).fontWeight(.medium)
                            HStack {
                                Button("Keep My Version") { model.keepMyVersion(of: group) }
                                Button("Use Version on Disk") { model.useVersionOnDisk(of: group) }
                            }
                        }
                    }
                }
                if !model.groupsWithIncompleteSnippets.isEmpty {
                    Text("Snippets Without an Abbreviation").font(.headline)
                    Text("These aren’t saved until they have an abbreviation.")
                        .font(.callout)
                    ForEach(model.groupsWithIncompleteSnippets) { group in
                        ForEach(group.incompleteSnippets) { snippet in
                            Button("\(group.name) › \(snippet.displayName)") {
                                model.expandedGroups.insert(group.id)
                                model.selection = .snippet(group: group.id, snippet: snippet.id)
                                model.snippetToFocus = snippet.id
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
                if !model.groupsWithErrors.isEmpty {
                    Text("Files With Errors").font(.headline)
                    ForEach(model.groupsWithErrors) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.relativePath).fontWeight(.medium)
                            Text(group.loadError ?? group.saveError ?? "").font(.callout)
                        }
                    }
                }
                if !model.duplicateTriggers.isEmpty {
                    Text("Duplicate Abbreviations").font(.headline)
                    Text("Espanso expands only one snippet per abbreviation.")
                        .font(.callout)
                    ForEach(model.duplicateTriggers) { duplicate in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(duplicate.trigger).font(.body.monospaced()).fontWeight(.medium)
                            ForEach(duplicate.locations, id: \.self) { location in
                                Text(location).font(.callout)
                            }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(width: 360, height: 340)
    }
}
