import Foundation
import Testing
@testable import EspansoKit

struct MatchFileTests {
    static let sample = """
    # Converted from TextExpander export: Sample.csv

    # yaml-language-server: $schema=https://example.com/schema.json

    matches:
      - trigger: ",.adb"
        replace: |2
          cd ~/Library/Android/sdk/platform-tools/
        label: "ADB"
        force_mode: keys

      # Auto Correct - Spelling
      - trigger: "abscence"
        replace: "absence"
        word: true
        propagate_case: true
      - trigger: ":date"
        replace: "{{mydate}}"
        vars:
          - name: mydate
            type: date
            params:
              format: "%m/%d/%Y"
      - triggers: [":hi", ":hello"]
        replace: Hi there!
      - regex: ":(?P<word>\\\\w+)/"
        replace: "{{word}}"
      - trigger: "bblurb"
        replace: |2-
          Hi {{form.first_name}},

            Indented line with # hash
          # not a comment
        vars:
          - name: form
            type: form
            params:
              layout: |-
                first name: [[first_name]]

      # And much more!
    """

    @Test func parsesModeledFields() throws {
        let file = try MatchFile.parse(Self.sample)
        #expect(file.headerLines.first == "# Converted from TextExpander export: Sample.csv")
        #expect(file.matches.count == 6)

        let adb = file.matches[0]
        #expect(adb.triggers == [",.adb"])
        #expect(adb.content == "cd ~/Library/Android/sdk/platform-tools/\n")
        #expect(adb.label == "ADB")
        #expect(adb.extraEntries == [YAMLEntry("force_mode", .plain("keys"))])

        let correction = file.matches[1]
        #expect(correction.leadingComments == ["# Auto Correct - Spelling"])
        #expect(correction.word == true)
        #expect(correction.propagateCase == true)

        #expect(file.matches[2].variableSummaries.first?.detail.hasSuffix("(%m/%d/%Y)") == true)
        #expect(file.matches[2].variableSummaries.first?.isUsed == true)
        #expect(file.matches[3].triggers == [":hi", ":hello"])
        #expect(file.matches[4].regex == ":(?P<word>\\w+)/")
        #expect(file.matches[4].triggerKind == .regex)
        #expect(file.matches[5].content == "Hi {{form.first_name}},\n\n  Indented line with # hash\n# not a comment")
        #expect(file.trailingComments == ["# And much more!"])
    }

    @Test func roundTripsWithoutChanges() throws {
        let file = try MatchFile.parse(Self.sample)
        let text = try file.verifiedYAMLText()
        let reparsed = try MatchFile.parse(text)
        #expect(reparsed.hasSameContent(as: file))
        // Writing twice is stable.
        #expect(reparsed.yamlText() == text)
    }

    @Test func preservesKeyOrderOfExistingMatches() throws {
        let file = try MatchFile.parse(Self.sample)
        let text = file.yamlText()
        #expect(text.contains("""
          - trigger: ",.adb"
            replace: |2
              cd ~/Library/Android/sdk/platform-tools/
            label: "ADB"
            force_mode: keys
        """))
    }

    @Test(arguments: [
        "plain",
        "",
        "trailing\n",
        "two trailing\n\n",
        "  leading spaces\nsecond",
        "\nleading newline",
        "tab\there\nnext",
        "quote \" and backslash \\",
        "carriage\r\nreturn",
        "\n\n",
        "emoji 🎉\nline",
        "#hash\n  - dash\nkey: value",
        "trailing spaces   \n   \nend",
    ])
    func roundTripsTrickyStrings(_ value: String) throws {
        var file = MatchFile()
        var snippet = Snippet(trigger: value.isEmpty ? "x" : value, content: value, label: value)
        snippet.vars = [.mapping([YAMLEntry("name", .plain("v")), YAMLEntry("type", .plain("echo")),
                                  YAMLEntry("params", .mapping([YAMLEntry("echo", .string(value))]))])]
        file.matches = [snippet]
        let text = try file.verifiedYAMLText()
        let reparsed = try MatchFile.parse(text)
        #expect(reparsed.matches.first?.content == value)
        #expect(reparsed.matches.first?.vars == snippet.vars)
    }

    @Test func emptyAndCommentOnlyFiles() throws {
        let empty = try MatchFile.parse("")
        #expect(empty.matches.isEmpty)
        #expect(try MatchFile.parse(empty.verifiedYAMLText()).matches.isEmpty)

        let commentsOnly = try MatchFile.parse("# just a comment\n")
        #expect(commentsOnly.headerLines == ["# just a comment"])
        #expect(commentsOnly.yamlText() == "# just a comment\n\nmatches: []\n")
    }

    @Test func keepsOtherTopLevelKeys() throws {
        let text = """
        imports:
          - "_shared.yml"
        global_vars:
          - name: name
            type: echo
            params:
              echo: "Chris"
        matches:
          - trigger: ":a"
            replace: "b"
        """
        let file = try MatchFile.parse(text)
        let reparsed = try MatchFile.parse(file.verifiedYAMLText())
        #expect(reparsed.topLevel.map(\.key) == ["imports", "global_vars", "matches"])
        #expect(reparsed.topLevel["global_vars"] == file.topLevel["global_vars"])
    }

    @Test func switchingTriggerFormKeepsPosition() throws {
        var file = try MatchFile.parse("matches:\n  - label: \"L\"\n    trigger: \"a\"\n    replace: \"b\"\n")
        file.matches[0].triggers = ["a", "c"]
        file.matches[0].contentKind = .markdown
        let entries = file.matches[0].yamlValue.entries!.map(\.key)
        #expect(entries == ["label", "triggers", "markdown"])
    }

    /// Yams expands aliases while parsing, so they are written back as copies of their anchor.
    @Test func expandsAliases() throws {
        let file = try MatchFile.parse("x: &a \"1\"\nmatches:\n  - trigger: *a\n    replace: b\n")
        #expect(file.matches[0].triggers == ["1"])
        _ = try file.verifiedYAMLText()
    }

    /// Reads the user's real Espanso files (if present) and checks that saving them would
    /// keep everything Espanso sees. Nothing is written.
    @Test func realEspansoFilesRoundTrip() throws {
        let matchDir = MatchFileStore.matchDirectory(in: MatchFileStore.defaultEspansoDirectory)
        for url in MatchFileStore.matchFileURLs(in: matchDir) {
            let file = try MatchFileStore.load(url)
            let text = try file.verifiedYAMLText()
            #expect(try MatchFile.parse(text).hasSameContent(as: file), "\(url.lastPathComponent)")
        }
    }
}
