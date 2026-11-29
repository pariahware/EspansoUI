import EspansoKit
import SwiftUI

/// A dialog that collects details for something inserted into a snippet.
enum InsertSheet: Identifiable, Hashable {
    case fillIn(FillInKind)
    case shell
    case nestedSnippet

    var id: Self { self }
}

/// The row of insert menus above the snippet text: date, time, cursor and clipboard,
/// fill-ins and scripts.
struct InsertToolbar: View {
    /// Espanso allows only one cursor marker per snippet.
    let contentHasCursor: Bool
    /// Inserts the token returned by the closure as one undoable action.
    let insert: (String, @escaping (inout Snippet) -> String) -> Void
    @Binding var activeSheet: InsertSheet?
    @AppStorage(ContentTextEditor.showInvisiblesDefaultsKey) private var showsInvisibles = false

    var body: some View {
        HStack(spacing: 16) {
            Menu {
                formatSections(DateFormatOption.dateSections, actionName: "Insert Date")
            } label: {
                Label("Date", systemImage: "calendar")
            }
            .help("Insert the current date")

            Menu {
                formatSections(DateFormatOption.timeSections, actionName: "Insert Time")
            } label: {
                Label("Time", systemImage: "clock")
            }
            .help("Insert the current time")

            Menu {
                Button("Cursor Position") { insert("Insert Cursor") { _ in Snippet.cursorToken } }
                    .disabled(contentHasCursor)
                Button("Clipboard Contents") { insert("Insert Clipboard") { $0.insertClipboardVariable() } }
            } label: {
                Label("Cursor", systemImage: "character.cursor.ibeam")
            }
            .help("Insert the cursor position or the clipboard contents")

            Menu {
                ForEach(FillInKind.allCases) { kind in
                    Button("\(kind.title)…") { activeSheet = .fillIn(kind) }
                }
            } label: {
                Label("Fill-ins", systemImage: "rectangle.and.pencil.and.ellipsis")
            }
            .help("Ask for a value when the snippet expands")

            Menu {
                Button("Shell Command…") { activeSheet = .shell }
                Button("Another Snippet…") { activeSheet = .nestedSnippet }
            } label: {
                Label("Scripts", systemImage: "apple.terminal")
            }
            .help("Insert command output or another snippet")

            Spacer()

            Toggle(isOn: $showsInvisibles) {
                Label("Show Invisibles", systemImage: "paragraphsign")
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .help("Show line breaks and tabs (⇧⌘I)")
        }
        .labelStyle(.titleAndIcon)
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func formatSections(_ sections: [[DateFormatOption]], actionName: String) -> some View {
        let now = Date()
        ForEach(sections.indices, id: \.self) { index in
            Section {
                ForEach(sections[index]) { option in
                    Button("\(option.title): \(option.example(for: now))") {
                        insert(actionName) { $0.insertDateVariable(format: option.strftime) }
                    }
                }
            }
        }
    }
}

/// Collects a fill-in name, a shell command or a nested snippet's abbreviation.
struct InsertSheetView: View {
    struct Result {
        var text: String
        var choices: [String]
    }

    let sheet: InsertSheet
    let onInsert: (Result) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var choicesText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(explanation)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            TextField(fieldLabel, text: $text, prompt: Text(placeholder))
                .font(sheet == .shell ? .body.monospaced() : .body)

            if sheet == .fillIn(.popupMenu) {
                Text("Choices, one per line:").font(.callout)
                TextEditor(text: $choicesText)
                    .frame(height: 100)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                    .accessibilityLabel("Choices, one per line")
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Insert") {
                    onInsert(Result(text: text.trimmingCharacters(in: .whitespacesAndNewlines), choices: choices))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var choices: [String] {
        choicesText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var isValid: Bool {
        let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return sheet == .fillIn(.popupMenu) ? hasText && !choices.isEmpty : hasText
    }

    private var title: String {
        switch sheet {
        case .fillIn(let kind): "Insert \(kind.title)"
        case .shell: "Insert Shell Command Output"
        case .nestedSnippet: "Insert Another Snippet"
        }
    }

    private var explanation: String {
        switch sheet {
        case .fillIn:
            "Espanso shows a form when the snippet expands and inserts what you enter here."
        case .shell:
            "The command runs when the snippet expands, and its output is inserted."
        case .nestedSnippet:
            "The other snippet’s expansion is inserted here."
        }
    }

    private var fieldLabel: String {
        switch sheet {
        case .fillIn: "Field name"
        case .shell: "Command"
        case .nestedSnippet: "Abbreviation"
        }
    }

    private var placeholder: String {
        switch sheet {
        case .fillIn: "First Name"
        case .shell: "echo \"Hello\""
        case .nestedSnippet: ":signature"
        }
    }
}
