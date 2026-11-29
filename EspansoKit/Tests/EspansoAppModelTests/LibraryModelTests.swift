import AppKit
import Foundation
import Testing
@testable import EspansoAppModel
import EspansoKit

/// Exercises the app's model against a temporary Espanso folder.
@MainActor
@Suite(.serialized)
final class LibraryModelTests {
    let root: URL
    let matchDir: URL
    let undo = UndoManager()

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "EspansoUITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        matchDir = root.appending(path: "match", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: matchDir, withIntermediateDirectories: true)
        try """
        # header
        matches:
          - trigger: ":a"
            replace: "one"
          - trigger: ":b"
            replace: "two"
        """.write(to: matchDir.appending(path: "base.yml"), atomically: true, encoding: .utf8)
        UserDefaults.standard.set(root.path(percentEncoded: false), forKey: LibraryModel.directoryDefaultsKey)
        UserDefaults.standard.set(false, forKey: LibraryModel.backupDefaultsKey)
        UserDefaults.standard.removeObject(forKey: LibraryModel.groupColorsDefaultsKey)
        undo.groupsByEvent = false
    }

    deinit {
        UserDefaults.standard.removeObject(forKey: LibraryModel.directoryDefaultsKey)
        UserDefaults.standard.removeObject(forKey: LibraryModel.backupDefaultsKey)
        UserDefaults.standard.removeObject(forKey: LibraryModel.groupColorsDefaultsKey)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel() -> LibraryModel {
        let model = LibraryModel()
        model.undoManager = undo
        return model
    }

    private func diskFile(_ name: String = "base.yml") throws -> MatchFile {
        try MatchFileStore.load(matchDir.appending(path: name))
    }

    private func undoable(_ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    @Test func typingAutosaves() async throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let binding = try #require(model.binding(for: group.file.matches[0].id, in: group))
        binding.wrappedValue.content = "edited"
        #expect(group.isDirty)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(!group.isDirty)
        #expect(try diskFile().matches[0].content == "edited")
    }

    @Test func snippetsWithoutAbbreviationAreHeldBack() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        undoable { model.newSnippet(in: group) }
        #expect(group.file.matches.count == 3)
        #expect(!group.isDirty)
        #expect(model.saveAll())
        #expect(try diskFile().matches.count == 2)
        #expect(model.warningCount == 1)

        let newID = try #require(group.incompleteSnippets.first?.id)
        model.binding(for: newID, in: group)!.wrappedValue.triggers = [":c"]
        #expect(group.isDirty)
        #expect(model.saveAll())
        #expect(try diskFile().matches.map(\.triggers) == [[":a"], [":b"], [":c"]])
    }

    @Test func undoAndRedoDelete() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let id = group.file.matches[0].id
        undoable { model.delete(id, in: group) }
        model.saveAll()
        #expect(try diskFile().matches.count == 1)

        #expect(undo.canUndo)
        #expect(undo.undoActionName == "Delete Snippet")
        undo.undo()
        model.saveAll()
        #expect(try diskFile().matches.map(\.content) == ["one", "two"])

        undo.redo()
        model.saveAll()
        #expect(try diskFile().matches.map(\.content) == ["two"])
    }

    @Test func insertIsOneUndoStep() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let id = group.file.matches[0].id
        undoable {
            model.edit(id, in: group, actionName: "Insert Date") { snippet in
                snippet.content += snippet.insertDateVariable(format: "%Y")
            }
        }
        #expect(group.file.matches[0].content == "one{{date}}")
        #expect(group.file.matches[0].vars.count == 1)
        undo.undo()
        #expect(group.file.matches[0].content == "one")
        #expect(group.file.matches[0].vars.isEmpty)
    }

    @Test func externalChangesAreNotOverwritten() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let url = matchDir.appending(path: "base.yml")
        try "matches:\n  - trigger: \":x\"\n    replace: \"external\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path(percentEncoded: false))

        model.binding(for: group.file.matches[0].id, in: group)!.wrappedValue.content = "mine"
        #expect(!model.saveAll())
        #expect(group.changedOnDisk)
        #expect(try diskFile().matches[0].content == "external")

        model.keepMyVersion(of: group)
        #expect(!group.changedOnDisk)
        #expect(try diskFile().matches[0].content == "mine")
    }

    @Test func reloadingAChangedFileRaisesReloadCount() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let url = matchDir.appending(path: "base.yml")
        let count = group.reloadCount
        model.reloadAll()
        #expect(group.reloadCount == count)

        try "matches:\n  - trigger: \":x\"\n    replace: \"external\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path(percentEncoded: false))
        model.reloadAll()
        #expect(group.file.matches[0].content == "external")
        #expect(group.reloadCount > count)
    }

    @Test func useVersionOnDiskDiscardsEdits() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let url = matchDir.appending(path: "base.yml")
        model.binding(for: group.file.matches[0].id, in: group)!.wrappedValue.content = "mine"
        try "matches:\n  - trigger: \":x\"\n    replace: \"external\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path(percentEncoded: false))
        #expect(!model.saveAll())

        undoable { model.useVersionOnDisk(of: group) }
        #expect(group.file.matches.map(\.content) == ["external"])
        #expect(!group.isDirty)
    }

    @Test func groupCreateRenameDeleteAreUndoable() throws {
        let model = makeModel()
        var created: GroupDocument?
        undoable { created = model.createGroup(named: "Work") }
        let group = try #require(created)
        #expect(FileManager.default.fileExists(atPath: matchDir.appending(path: "Work.yml").path(percentEncoded: false)))

        undoable { model.rename(group, to: "Office") }
        #expect(group.name == "Office")
        #expect(FileManager.default.fileExists(atPath: matchDir.appending(path: "Office.yml").path(percentEncoded: false)))
        undo.undo()
        #expect(group.name == "Work")

        undoable { model.delete(group) }
        #expect(!model.groups.contains { $0 === group })
        #expect(!FileManager.default.fileExists(atPath: matchDir.appending(path: "Work.yml").path(percentEncoded: false)))
        undo.undo()
        #expect(model.groups.contains { $0 === group })
        #expect(FileManager.default.fileExists(atPath: matchDir.appending(path: "Work.yml").path(percentEncoded: false)))
    }

    @Test func halfTypedAbbreviationsAreNotSaved() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let id = group.file.matches[0].id
        let binding = try #require(model.binding(for: id, in: group))

        model.beginEditingAbbreviation(id, in: group)
        binding.wrappedValue.triggers = [":"]
        binding.wrappedValue.content = "typed while editing"
        #expect(model.saveAll())
        var onDisk = try diskFile()
        #expect(onDisk.matches[0].triggers == [":a"])           // held back
        #expect(onDisk.matches[0].content == "typed while editing") // other edits still save
        #expect(model.duplicateTriggers.isEmpty)

        binding.wrappedValue.triggers = [":alpha"]
        model.endEditingAbbreviation(in: group)
        #expect(model.saveAll())
        onDisk = try diskFile()
        #expect(onDisk.matches[0].triggers == [":alpha"])
    }

    @Test func switchingAppsCommitsTheAbbreviation() throws {
        let model = makeModel()
        let group = try #require(model.groups.first)
        let id = group.file.matches[0].id
        model.beginEditingAbbreviation(id, in: group)
        model.binding(for: id, in: group)!.wrappedValue.triggers = [":done"]
        model.saveAll(committingAbbreviations: true)
        #expect(try diskFile().matches[0].triggers == [":done"])
        // Still held: further typing isn't saved until focus leaves.
        model.binding(for: id, in: group)!.wrappedValue.triggers = [":don"]
        model.saveAll()
        #expect(try diskFile().matches[0].triggers == [":done"])
    }

    @Test func neighboringGroupsGetDifferentStableColors() throws {
        for name in ["c", "d", "e", "f", "g", "h", "i", "j", "k"] {
            try "matches: []\n".write(to: matchDir.appending(path: "\(name).yml"), atomically: true, encoding: .utf8)
        }
        let model = makeModel()
        let indices = model.groups.map { model.colorIndex(for: $0) }
        for (a, b) in zip(indices, indices.dropFirst()) { #expect(a != b) }
        #expect(Set(indices.prefix(GroupColor.palette.count)).count == GroupColor.palette.count)

        // Renaming keeps the color; a new model reads the saved colors.
        let first = model.groups[0]
        let color = model.colorIndex(for: first)
        undoable { model.rename(first, to: "zz-renamed") }
        #expect(model.colorIndex(for: first) == color)
        let reloaded = makeModel()
        #expect(reloaded.groups.map { reloaded.colorIndex(for: $0) }.sorted() == model.groups.map { model.colorIndex(for: $0) }.sorted())
    }

    @Test func moveToPosition() throws {
        try "matches:\n  - trigger: \":x\"\n    replace: \"x\"\n  - trigger: \":y\"\n    replace: \"y\"\n"
            .write(to: matchDir.appending(path: "other.yml"), atomically: true, encoding: .utf8)
        let model = makeModel()
        let base = try #require(model.groups.first { $0.name == "base" })
        let other = try #require(model.groups.first { $0.name == "other" })
        undoable { model.move(base.file.matches[0].id, from: base, to: other, at: 1) }
        #expect(other.file.matches.map(\.content) == ["x", "one", "y"])
        #expect(base.file.matches.map(\.content) == ["two"])
        undo.undo()
        #expect(other.file.matches.map(\.content) == ["x", "y"])
        #expect(base.file.matches.map(\.content) == ["one", "two"])
    }
}
