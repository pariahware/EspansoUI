import Foundation
import Testing
@testable import EspansoKit

struct PlaceholderTests {
    @Test func dateVariablesAreReused() {
        var snippet = Snippet(trigger: "x", content: "")
        #expect(snippet.insertDateVariable(format: "%Y") == "{{date}}")
        #expect(snippet.insertDateVariable(format: "%m") == "{{date2}}")
        #expect(snippet.insertDateVariable(format: "%Y") == "{{date}}")
        #expect(snippet.insertDateVariable(format: "%H:%M") == "{{time}}")
        #expect(snippet.vars.count == 3)
    }

    @Test func fillInsBuildAFormVariable() throws {
        var snippet = Snippet(trigger: "x", content: "")
        #expect(snippet.insertFillIn(name: "First Name", kind: .singleLine) == "{{form.first_name}}")
        #expect(snippet.insertFillIn(name: "Notes", kind: .multiLine) == "{{form.notes}}")
        #expect(snippet.insertFillIn(name: "Size", kind: .popupMenu, choices: ["S", "M"]) == "{{form.size}}")
        #expect(snippet.vars.count == 1)
        let params = try #require(snippet.vars[0]["params"])
        #expect(params["layout"]?.scalarText == "First Name: [[first_name]]\nNotes: [[notes]]\nSize: [[size]]")
        #expect(params["fields"]?["notes"]?["multiline"] == .plain("true"))
        #expect(params["fields"]?["size"]?["values"] == .sequence([.string("S"), .string("M")]))

        var file = MatchFile()
        file.matches = [snippet]
        _ = try file.verifiedYAMLText()
    }

    @Test func fillInsInFormSnippetsUseFormFields() {
        var snippet = Snippet(trigger: "x", content: "Hello ")
        snippet.contentKind = .form
        #expect(snippet.insertFillIn(name: "name", kind: .multiLine) == "[[name]]")
        #expect(snippet.extraEntries["form_fields"]?["name"]?["multiline"] == .plain("true"))
    }

    @Test func fieldIdentifiers() {
        #expect(Snippet.fieldIdentifier(" Repo name! ") == "repo_name")
        #expect(Snippet.fieldIdentifier("???") == "field")
    }

    @Test func dateExamples() {
        let date = Date(timeIntervalSince1970: 978_307_200 + 86_400 * 3) // Jan 4, 2001 UTC-ish
        let option = DateFormatOption(title: "Year", strftime: "%Y", pattern: "yyyy")
        #expect(option.example(for: date, locale: Locale(identifier: "en_US_POSIX")) == "2001")
    }
}

struct VariableSyncTests {
    @Test func removingAVariableRemovesItsReferences() {
        var snippet = Snippet(trigger: "x", content: "")
        snippet.content = "A " + snippet.insertDateVariable(format: "%Y") + " B {{ date }} C {{date2}}"
        snippet.removeVariable(at: 0)
        #expect(snippet.content == "A  B  C {{date2}}")
        #expect(snippet.vars.isEmpty)
    }

    @Test func removingAFormRemovesFieldReferences() {
        var snippet = Snippet(trigger: "x", content: "")
        snippet.content = "Hi " + snippet.insertFillIn(name: "Name", kind: .singleLine) + "!"
        #expect(snippet.content == "Hi {{form.name}}!")
        snippet.removeVariable(at: 0)
        #expect(snippet.content == "Hi !")
    }

    @Test func detectsUnusedVariables() {
        var snippet = Snippet(trigger: "x", content: "")
        let token = snippet.insertShellVariable(command: "date")
        #expect(snippet.variableSummaries[0].isUsed == false)
        snippet.content = token
        #expect(snippet.variableSummaries[0].isUsed)
        // Referenced from another variable's parameters.
        snippet.content = ""
        snippet.vars.append(.mapping([
            YAMLEntry("name", .plain("upper")), YAMLEntry("type", .plain("shell")),
            YAMLEntry("params", .mapping([YAMLEntry("cmd", .string("echo {{output}} | tr a-z A-Z"))])),
        ]))
        #expect(snippet.isVariableUsed("output"))
        #expect(!snippet.isVariableUsed("upper"))
    }

    @Test func strftimeExamples() {
        let date = Date(timeIntervalSince1970: 1_000_000_000) // 2001-09-09 01:46:40 UTC
        let posix = Locale(identifier: "en_US_POSIX")
        #expect(DateFormatOption.dateFormatterPattern(fromStrftime: "%m/%d/%Y") == "MM'/'dd'/'yyyy")
        #expect(DateFormatOption.dateFormatterPattern(fromStrftime: "%A; %B %-d, %Y") == "EEEE'; 'MMMM' 'd', 'yyyy")
        #expect(DateFormatOption.dateFormatterPattern(fromStrftime: "100%% o'clock %Y") == "'100% o''clock 'yyyy")
        #expect(DateFormatOption.dateFormatterPattern(fromStrftime: "%Q") == nil)
        #expect(DateFormatOption.example(strftime: "%Y", date: date, locale: posix) == "2001")
    }
}
