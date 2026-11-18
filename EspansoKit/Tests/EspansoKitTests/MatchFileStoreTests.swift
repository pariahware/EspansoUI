import Foundation
import Testing
@testable import EspansoKit

struct MatchFileStoreTests {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "EspansoKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func saveWritesFileAndBacksUpOriginal() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let matchDir = root.appending(path: "match")
        let backups = root.appending(path: "backups")
        let url = matchDir.appending(path: "sub/test.yml")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = "# header\nmatches:\n  - trigger: \":a\"\n    replace: \"one\"\n"
        try original.write(to: url, atomically: true, encoding: .utf8)

        #expect(MatchFileStore.matchFileURLs(in: matchDir).map { MatchFileStore.relativePath(of: $0, in: matchDir) } == ["sub/test.yml"])

        var file = try MatchFileStore.load(url)
        file.matches[0].content = "two"
        try MatchFileStore.save(file, to: url, backupDirectory: backups, relativePath: "sub/test.yml")

        let reloaded = try MatchFileStore.load(url)
        #expect(reloaded.matches[0].content == "two")
        #expect(reloaded.headerLines == ["# header"])

        let backupFolders = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        #expect(backupFolders.count == 1)
        let backedUp = try String(contentsOf: backupFolders[0].appending(path: "sub/test.yml"), encoding: .utf8)
        #expect(backedUp == original)
    }

    /// Edits one snippet in a copy of the user's real files and checks nothing else changes.
    @Test func editingOneSnippetLeavesOthersUntouched() throws {
        let realMatchDir = MatchFileStore.matchDirectory(in: MatchFileStore.defaultEspansoDirectory)
        let urls = MatchFileStore.matchFileURLs(in: realMatchDir)
        guard let source = urls.first(where: { ((try? MatchFileStore.load($0))?.matches.count ?? 0) > 1 }) else { return }

        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = root.appending(path: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: copy)

        let before = try MatchFileStore.load(copy)
        var edited = before
        edited.matches[0].label = "Edited by test"
        try MatchFileStore.save(edited, to: copy, backupDirectory: nil, relativePath: copy.lastPathComponent)
        let after = try MatchFileStore.load(copy)

        #expect(after.matches[0].label == "Edited by test")
        #expect(after.matches.count == before.matches.count)
        for (a, b) in zip(after.matches.dropFirst(), before.matches.dropFirst()) {
            #expect(a.yamlValue == b.yamlValue)
            #expect(a.leadingComments == b.leadingComments)
        }
    }

    @Test func sanitizesGroupNames() {
        #expect(MatchFileStore.sanitizedFileName("My/Group: 1") == "My-Group- 1")
        #expect(MatchFileStore.sanitizedFileName("  ..hidden ") == "hidden")
    }
}
