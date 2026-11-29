import AppKit
import EspansoKit
import SwiftUI
import UniformTypeIdentifiers

/// The right-hand editor for one snippet.
///
/// Typing goes straight through the `snippet` binding (text fields handle their own undo).
/// Every other change goes through `change(_:_:)` so it can be undone with ⌘Z.
struct SnippetEditorView: View {
    @Environment(LibraryModel.self) private var model
    @Binding var snippet: Snippet
    let group: GroupDocument

    @State private var textSelection: NSRange
    @State private var contentFocusRequest = 0
    @AppStorage(ContentTextEditor.showInvisiblesDefaultsKey) private var showsInvisibles = false
    @State private var activeSheet: InsertSheet?
    @State private var showingYAML = false
    @State private var newTrigger = ""
    @State private var addingTrigger = false
    @FocusState private var focusedField: Field?

    private enum Field { case content, label, abbreviation }

    init(snippet: Binding<Snippet>, group: GroupDocument) {
        _snippet = snippet
        self.group = group
        // Insert menus append until the user places the cursor.
        let end = (snippet.wrappedValue.content as NSString).length
        _textSelection = State(initialValue: NSRange(location: end, length: 0))
    }

    private var isReadOnly: Bool { group.isReadOnly }
    private var isMissingAbbreviation: Bool { snippet.primaryAbbreviation.isEmpty && !isReadOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldBox(title: "Content:") {
                Picker("Content type", selection: binding(\.contentKind, "Change Content Type")) {
                    ForEach(ContentKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            VStack(spacing: 0) {
                InsertToolbar(
                    contentHasCursor: snippet.content.contains(Snippet.cursorToken),
                    insert: insert,
                    activeSheet: $activeSheet
                )
                .disabled(isReadOnly || snippet.contentKind == .imagePath)
                Divider()
                contentEditor
            }
            .frame(maxHeight: .infinity)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))

            VStack(alignment: .leading, spacing: 10) {
                if !snippet.vars.isEmpty {
                    VariablesView(snippet: snippet) { index in
                        change("Remove Variable") { $0.removeVariable(at: index) }
                    }
                }

                HStack(spacing: 8) {
                    FieldBox(title: "Label:") {
                        TextField("Label", text: labelBinding, prompt: Text("Optional name shown in the list"))
                            .textFieldStyle(.plain)
                            .focused($focusedField, equals: .label)
                            .labelsHidden()
                    }
                    Button {
                        showingYAML.toggle()
                    } label: {
                        Image(systemName: "eye")
                            .frame(width: 36, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background(RoundedRectangle(cornerRadius: 6).fill(.background))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                    .help("Show this snippet’s Espanso YAML")
                    .accessibilityLabel("Show YAML")
                    .popover(isPresented: $showingYAML, arrowEdge: .bottom) {
                        YAMLPreview(snippet: snippet)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        FieldBox(title: snippet.triggerKind == .regex ? "Regex:" : "Abbreviation:", isInvalid: isMissingAbbreviation) {
                            HStack(spacing: 4) {
                                TextField(
                                    snippet.triggerKind == .regex ? "Regex" : "Abbreviation",
                                    text: abbreviationBinding,
                                    prompt: Text(snippet.triggerKind == .regex ? "Regular expression" : "Text that triggers this snippet")
                                )
                                .textFieldStyle(.plain)
                                .font(.body.monospaced())
                                .focused($focusedField, equals: .abbreviation)
                                .labelsHidden()
                                .autocorrectionDisabled()
                                .onSubmit { model.endEditingAbbreviation(in: group) }
                                if snippet.triggerKind == .trigger {
                                    Button {
                                        addingTrigger = true
                                    } label: {
                                        Image(systemName: "plus.circle")
                                            .frame(width: 28, height: 28)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(snippet.primaryAbbreviation.isEmpty)
                                    .help("Add another abbreviation for this snippet")
                                    .accessibilityLabel("Add another abbreviation")
                                }
                            }
                        }
                        FieldBox {
                            Picker("Case handling", selection: caseBinding) {
                                Text("Case Sensitive (aB, Ab, ab differ)").tag(false)
                                Text("Adapt to Case of Abbreviation").tag(true)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        .frame(maxWidth: 300)
                    }
                    if isMissingAbbreviation {
                        Label("Add an abbreviation. This snippet isn’t saved until it has one.", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .symbolRenderingMode(.multicolor)
                    }
                }

                HStack(spacing: 8) {
                    FieldBox(title: "Expand:") {
                        Picker("Expand", selection: wordBinding) {
                            Text("Anywhere, Even Inside Words").tag(false)
                            Text("Only as a Whole Word").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    FieldBox(title: "Match:") {
                        Picker("Match type", selection: triggerKindBinding) {
                            Text("Abbreviation").tag(TriggerKind.trigger)
                            Text("Regular Expression").tag(TriggerKind.regex)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .frame(maxWidth: 300)
                }

                if snippet.triggerKind == .trigger && snippet.triggers.count > 1 {
                    additionalTriggers
                }

                if !otherKeys.isEmpty {
                    Text("Also keeps these Espanso options: \(otherKeys.joined(separator: ", ")). Click \(Image(systemName: "eye")) to view them.")
                        .font(.callout)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .disabled(isReadOnly)
        .defaultFocus($focusedField, .content)
        // Hold the saved abbreviation steady while it's being typed (see LibraryModel).
        .onChange(of: focusedField) { old, new in
            if new == .abbreviation {
                model.beginEditingAbbreviation(snippet.id, in: group)
            } else if old == .abbreviation {
                model.endEditingAbbreviation(in: group)
            }
        }
        .onDisappear {
            if group.heldAbbreviation?.snippetID == snippet.id { model.endEditingAbbreviation(in: group) }
        }
        .onAppear(perform: focusIfNew)
        .onChange(of: model.snippetToFocus) { focusIfNew() }
        .sheet(item: $activeSheet) { sheet in
            InsertSheetView(sheet: sheet) { result in
                applySheetResult(sheet, result)
            }
        }
        .alert("Add Abbreviation", isPresented: $addingTrigger) {
            TextField("Abbreviation", text: $newTrigger)
            Button("Add") {
                let trimmed = newTrigger.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, !snippet.triggers.contains(trimmed) {
                    change("Add Abbreviation") { $0.triggers.append(trimmed) }
                }
                newTrigger = ""
            }
            Button("Cancel", role: .cancel) { newTrigger = "" }
        } message: {
            Text("Espanso expands this snippet when you type any of its abbreviations.")
        }
    }

    // MARK: Content

    @ViewBuilder private var contentEditor: some View {
        if snippet.contentKind == .imagePath {
            HStack {
                TextField("Image path", text: $snippet.content, prompt: Text("Path to an image file, for example $CONFIG/images/logo.png"))
                    .textFieldStyle(.roundedBorder)
                Button("Choose…", action: chooseImage)
            }
            .padding(10)
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            ContentTextEditor(
                text: $snippet.content,
                selection: $textSelection,
                focusRequest: contentFocusRequest,
                reloadCount: group.reloadCount,
                isMonospaced: snippet.contentKind != .plainText,
                showsInvisibles: showsInvisibles
            )
            .focused($focusedField, equals: .content)
            .frame(minHeight: 120, maxHeight: .infinity)
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            change("Choose Image") { $0.content = url.path(percentEncoded: false) }
        }
    }

    /// Applies a non-typing change as one undoable step.
    private func change(_ actionName: String, _ mutation: (inout Snippet) -> Void) {
        model.edit(snippet.id, in: group, actionName: actionName, mutation)
    }

    /// Inserts a token at the cursor (replacing any selected text) as one undoable step.
    /// `makeToken` may also add a variable to the snippet.
    private func insert(_ actionName: String, _ makeToken: @escaping (inout Snippet) -> String) {
        // NSString keeps UTF-16 offsets exact, even next to a CRLF.
        let length = (snippet.content as NSString).length
        let location = min(textSelection.location, length)
        let range = NSRange(location: location, length: min(textSelection.length, length - location))
        change(actionName) { snippet in
            let token = makeToken(&snippet)
            snippet.content = (snippet.content as NSString).replacingCharacters(in: range, with: token)
            textSelection = NSRange(location: location + (token as NSString).length, length: 0)
        }
        contentFocusRequest += 1
    }

    private func applySheetResult(_ sheet: InsertSheet, _ result: InsertSheetView.Result) {
        switch sheet {
        case .fillIn(let kind):
            insert("Insert Fill-in") { $0.insertFillIn(name: result.text, kind: kind, choices: result.choices) }
        case .shell:
            insert("Insert Shell Command") { $0.insertShellVariable(command: result.text) }
        case .nestedSnippet:
            insert("Insert Snippet") { $0.insertNestedSnippet(trigger: result.text) }
        }
    }

    // MARK: Triggers

    private var additionalTriggers: some View {
        HStack(alignment: .center, spacing: 6) {
            Text("Also expands from:")
            ForEach(Array(snippet.triggers.dropFirst().enumerated()), id: \.offset) { offset, trigger in
                HStack(spacing: 0) {
                    Text(trigger)
                        .font(.callout.monospaced())
                        .padding(.leading, 8)
                    Button {
                        change("Remove Abbreviation") { $0.triggers.remove(at: offset + 1) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Remove \(trigger)")
                    .accessibilityLabel("Remove abbreviation \(trigger)")
                }
                .background(Capsule().fill(.quaternary))
            }
        }
        .font(.callout)
    }

    private var otherKeys: [String] {
        snippet.extraEntries.map(\.key).filter { $0 != "__raw__" }
    }

    private func focusIfNew() {
        if model.snippetToFocus == snippet.id {
            focusedField = .abbreviation
            model.snippetToFocus = nil
        }
    }

    // MARK: Bindings

    /// A binding whose changes are recorded for undo.
    private func binding<Value: Equatable>(_ keyPath: WritableKeyPath<Snippet, Value>, _ actionName: String) -> Binding<Value> {
        Binding(
            get: { snippet[keyPath: keyPath] },
            set: { newValue in
                guard snippet[keyPath: keyPath] != newValue else { return }
                change(actionName) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private var labelBinding: Binding<String> {
        Binding(get: { snippet.label ?? "" }, set: { snippet.label = $0.isEmpty ? nil : $0 })
    }

    private var abbreviationBinding: Binding<String> {
        Binding(
            get: { snippet.primaryAbbreviation },
            set: { newValue in
                if snippet.triggerKind == .regex {
                    snippet.regex = newValue
                } else if snippet.triggers.isEmpty {
                    snippet.triggers = [newValue]
                } else {
                    snippet.triggers[0] = newValue
                }
            }
        )
    }

    private var triggerKindBinding: Binding<TriggerKind> {
        Binding(
            get: { snippet.triggerKind },
            set: { kind in
                guard kind != snippet.triggerKind else { return }
                change(kind == .regex ? "Use Regular Expression" : "Use Abbreviation") { snippet in
                    let current = snippet.primaryAbbreviation
                    if kind == .regex {
                        snippet.regex = current
                        snippet.triggers = []
                    } else {
                        snippet.triggers = [current]
                        snippet.regex = nil
                    }
                }
            }
        )
    }

    /// `propagate_case` is written only when turned on, and removed when turned off unless the
    /// file had it explicitly.
    private var caseBinding: Binding<Bool> {
        Binding(
            get: { snippet.propagateCase ?? false },
            set: { newValue in
                change("Change Case Handling") { $0.propagateCase = newValue ? true : ($0.propagateCase == nil ? nil : false) }
            }
        )
    }

    private var wordBinding: Binding<Bool> {
        Binding(
            get: { snippet.word ?? false },
            set: { newValue in
                change("Change Expansion") { $0.word = newValue ? true : ($0.word == nil ? nil : false) }
            }
        )
    }
}

/// A rounded box with a title on the left, like the editor fields in the reference design.
/// The title is hidden from VoiceOver; the control inside carries its own label.
struct FieldBox<Content: View>: View {
    var title: String?
    var isInvalid = false
    @ViewBuilder var content: Content

    init(title: String? = nil, isInvalid: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.isInvalid = isInvalid
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            if let title {
                Text(title)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(maxHeight: .infinity)
                    .background(.quinary)
                    .accessibilityHidden(true)
                Divider()
            }
            content
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 32)
        .fixedSize(horizontal: false, vertical: true)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isInvalid ? AnyShapeStyle(.orange) : AnyShapeStyle(.separator), lineWidth: isInvalid ? 2 : 1)
        )
    }
}

// MARK: - Variables

private struct VariablesView: View {
    let snippet: Snippet
    let onRemove: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Variables")
                .font(.callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ForEach(snippet.variableSummaries) { variable in
                HStack(spacing: 8) {
                    Text(variable.type == "form" ? "{{\(variable.name).…}}" : Snippet.token(for: variable.name))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    Text(variable.type)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.quaternary))
                    Text(variable.detail)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if !variable.isUsed {
                        Label("Not used in text", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange))
                            .help("Nothing in this snippet uses {{\(variable.name)}}. Espanso may still evaluate it.")
                    }
                    Spacer()
                    Button {
                        onRemove(variable.index)
                    } label: {
                        Image(systemName: "minus.circle")
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Remove this variable and its {{\(variable.name)}} references in the text")
                    .accessibilityLabel("Remove variable \(variable.name)")
                }
                .accessibilityElement(children: .contain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quinary))
    }
}

// MARK: - YAML preview

private struct YAMLPreview: View {
    let snippet: Snippet

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(snippet.yamlText)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 360, idealWidth: 480, maxWidth: 640, minHeight: 120, idealHeight: 260, maxHeight: 480)
    }
}
