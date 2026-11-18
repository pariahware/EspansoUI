import Foundation

/// A date or time format offered in the insert menus.
public struct DateFormatOption: Identifiable, Hashable, Sendable {
    /// Title shown before the example, such as "Month".
    public let title: String
    /// The chrono/strftime format Espanso uses.
    public let strftime: String
    /// The equivalent `DateFormatter` pattern, used to show a live example.
    public let pattern: String

    public var id: String { strftime }

    /// A live example for any strftime format, or nil if it uses codes this app can't preview.
    public static func example(strftime format: String, date: Date = Date(), locale: Locale = .current) -> String? {
        guard let pattern = dateFormatterPattern(fromStrftime: format) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// Converts a chrono/strftime format to a `DateFormatter` pattern.
    static func dateFormatterPattern(fromStrftime format: String) -> String? {
        let codes: [String: String] = [
            "Y": "yyyy", "y": "yy", "m": "MM", "-m": "M", "d": "dd", "-d": "d", "e": "d",
            "B": "MMMM", "b": "MMM", "h": "MMM", "A": "EEEE", "a": "EEE",
            "H": "HH", "-H": "H", "I": "hh", "-I": "h", "M": "mm", "S": "ss", "p": "a",
            "j": "DDD", "Z": "zzz", "z": "xx",
            "D": "MM/dd/yy", "F": "yyyy-MM-dd", "T": "HH:mm:ss", "R": "HH:mm", "r": "hh:mm:ss a",
        ]
        var pattern = ""
        var literal = ""
        func flushLiteral() {
            guard !literal.isEmpty else { return }
            pattern += "'" + literal.replacingOccurrences(of: "'", with: "''") + "'"
            literal = ""
        }
        var characters = Array(format)[...]
        while let character = characters.popFirst() {
            guard character == "%" else {
                literal.append(character)
                continue
            }
            guard let next = characters.popFirst() else { return nil }
            if next == "%" {
                literal.append("%")
                continue
            }
            var code = String(next)
            if next == "-", let letter = characters.popFirst() { code += String(letter) }
            guard let mapped = codes[code] else { return nil }
            flushLiteral()
            pattern += mapped
        }
        flushLiteral()
        return pattern
    }

    public func example(for date: Date = Date(), locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// Date format sections, separated by dividers in the menu.
    public static let dateSections: [[DateFormatOption]] = [
        [
            .init(title: "Year", strftime: "%Y", pattern: "yyyy"),
            .init(title: "Year", strftime: "%y", pattern: "yy"),
        ],
        [
            .init(title: "Month", strftime: "%B", pattern: "MMMM"),
            .init(title: "Month", strftime: "%b", pattern: "MMM"),
            .init(title: "Month", strftime: "%m", pattern: "MM"),
            .init(title: "Month", strftime: "%-m", pattern: "M"),
        ],
        [
            .init(title: "Day", strftime: "%A", pattern: "EEEE"),
            .init(title: "Day", strftime: "%a", pattern: "EEE"),
            .init(title: "Day", strftime: "%d", pattern: "dd"),
            .init(title: "Day", strftime: "%-d", pattern: "d"),
        ],
        [
            .init(title: "Date", strftime: "%m/%d/%Y", pattern: "MM/dd/yyyy"),
            .init(title: "Date", strftime: "%Y-%m-%d", pattern: "yyyy-MM-dd"),
            .init(title: "Date", strftime: "%B %-d, %Y", pattern: "MMMM d, yyyy"),
            .init(title: "Date", strftime: "%A, %B %-d, %Y", pattern: "EEEE, MMMM d, yyyy"),
        ],
    ]

    public static let timeSections: [[DateFormatOption]] = [
        [
            .init(title: "Hour", strftime: "%H", pattern: "HH"),
            .init(title: "Hour", strftime: "%-I", pattern: "h"),
            .init(title: "Minute", strftime: "%M", pattern: "mm"),
            .init(title: "Second", strftime: "%S", pattern: "ss"),
            .init(title: "AM/PM", strftime: "%p", pattern: "a"),
        ],
        [
            .init(title: "Time", strftime: "%H:%M", pattern: "HH:mm"),
            .init(title: "Time", strftime: "%-I:%M %p", pattern: "h:mm a"),
            .init(title: "Time", strftime: "%H:%M:%S", pattern: "HH:mm:ss"),
            .init(title: "Date & Time", strftime: "%Y-%m-%d %H:%M", pattern: "yyyy-MM-dd HH:mm"),
        ],
    ]
}

/// A fill-in field type offered in the Fill-ins menu.
public enum FillInKind: String, CaseIterable, Identifiable, Sendable {
    case singleLine
    case multiLine
    case popupMenu

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .singleLine: "Single-Line Field"
        case .multiLine: "Multi-Line Field"
        case .popupMenu: "Popup Menu"
        }
    }
}

/// A short description of one entry in a snippet's `vars:` list.
public struct VariableSummary: Identifiable, Hashable, Sendable {
    public let index: Int
    public let name: String
    public let type: String
    public let detail: String
    /// False when nothing in the snippet references the variable.
    public let isUsed: Bool

    public var id: Int { index }
}

// MARK: - Editing helpers

extension Snippet {
    /// The text that references a variable in the expansion.
    public static func token(for name: String) -> String { "{{\(name)}}" }

    /// Espanso's cursor marker.
    public static let cursorToken = "$|$"

    public var variableNames: [String] {
        vars.compactMap { $0["name"]?.scalarText }
    }

    public var variableSummaries: [VariableSummary] {
        vars.enumerated().map { index, value in
            let type = value["type"]?.scalarText ?? "?"
            let params = value["params"]
            let detail: String = switch type {
            case "date":
                [
                    params?["format"]?.scalarText.map { format in
                        DateFormatOption.example(strftime: format).map { "\($0)  (\(format))" } ?? format
                    },
                    params?["offset"]?.scalarText.map { "offset \($0)s" },
                ]
                .compactMap { $0 }.joined(separator: ", ")
            case "shell", "script":
                params?["cmd"]?.scalarText ?? params?["args"]?.items?.compactMap(\.scalarText).joined(separator: " ") ?? ""
            case "form":
                params?["layout"]?.scalarText?.replacingOccurrences(of: "\n", with: " ⏎ ") ?? ""
            case "match":
                params?["trigger"]?.scalarText ?? ""
            case "choice", "random":
                "\(params?["values"]?.items?.count ?? 0) values"
            default:
                ""
            }
            let name = value["name"]?.scalarText ?? "?"
            return VariableSummary(index: index, name: name, type: type, detail: detail, isUsed: isVariableUsed(name))
        }
    }

    /// Whether `name` is referenced as `{{name}}` or `{{name.field}}` in the content, or in another
    /// variable's parameters (Espanso lets variables use earlier ones).
    public func isVariableUsed(_ name: String) -> Bool {
        func references(_ text: String) -> Bool {
            Self.referenceRanges(of: name, in: text).isEmpty == false
        }
        if references(content) { return true }
        for value in vars where value["name"]?.scalarText != name {
            if value.allScalarTexts.contains(where: references) { return true }
        }
        for entry in extraEntries where entry.value.allScalarTexts.contains(where: references) {
            return true
        }
        return false
    }

    /// Ranges of `{{name}}` and `{{name.anything}}` in `text`, allowing spaces inside the braces.
    static func referenceRanges(of name: String, in text: String) -> [Range<String.Index>] {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        guard let regex = try? NSRegularExpression(pattern: "\\{\\{\\s*\(escaped)(\\.[^}]*)?\\s*\\}\\}") else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    /// A variable name based on `base` that is not used yet, such as `date`, `date2`, `date3`.
    public func uniqueVariableName(_ base: String) -> String {
        let existing = Set(variableNames)
        if !existing.contains(base) { return base }
        var counter = 2
        while existing.contains("\(base)\(counter)") { counter += 1 }
        return "\(base)\(counter)"
    }

    /// Adds a variable unless an identical one exists. Returns the variable's name.
    @discardableResult
    mutating func addVariable(base: String, type: String, params: [YAMLEntry]?) -> String {
        if let existing = vars.first(where: { value in
            value["type"]?.scalarText == type && value["params"]?.entries == params
        }), let name = existing["name"]?.scalarText {
            return name
        }
        let name = uniqueVariableName(base)
        var entries = [YAMLEntry("name", .plain(name)), YAMLEntry("type", .plain(type))]
        if let params { entries.append(YAMLEntry("params", .mapping(params))) }
        vars.append(.mapping(entries))
        return name
    }

    /// Adds a date variable with `format` and returns the token to insert.
    public mutating func insertDateVariable(format: String) -> String {
        let base = format.contains("%H") || format.contains("%I") || format.contains("%M") ? "time" : "date"
        return Self.token(for: addVariable(base: base, type: "date", params: [YAMLEntry("format", .string(format))]))
    }

    public mutating func insertClipboardVariable() -> String {
        Self.token(for: addVariable(base: "clipboard", type: "clipboard", params: nil))
    }

    public mutating func insertShellVariable(command: String) -> String {
        Self.token(for: addVariable(base: "output", type: "shell", params: [YAMLEntry("cmd", .string(command))]))
    }

    /// Adds a variable that expands another snippet by its trigger.
    public mutating func insertNestedSnippet(trigger: String) -> String {
        Self.token(for: addVariable(base: "nested", type: "match", params: [YAMLEntry("trigger", .string(trigger))]))
    }

    /// Adds a fill-in field and returns the text to insert into the content.
    ///
    /// For plain text, Markdown and HTML snippets the field goes into a `form` variable
    /// (created if needed) and the returned token is `{{form.field}}`. For Form snippets the
    /// content is the form layout itself, so the returned token is `[[field]]`.
    public mutating func insertFillIn(name rawName: String, kind: FillInKind, choices: [String] = []) -> String {
        let field = Self.fieldIdentifier(rawName)
        let fieldOptions: [YAMLEntry]? = switch kind {
        case .singleLine: nil
        case .multiLine: [YAMLEntry("multiline", .bool(true))]
        case .popupMenu: [YAMLEntry("type", .plain("choice")), YAMLEntry("values", .sequence(choices.map { .string($0) }))]
        }

        if contentKind == .form {
            if let options = fieldOptions {
                var fields = extraEntries["form_fields"]?.entries ?? []
                fields.set(field, .mapping(options))
                extraEntries.set("form_fields", .mapping(fields))
            }
            return "[[\(field)]]"
        }

        let formIndex = vars.firstIndex { $0["type"]?.scalarText == "form" }
        let formName: String
        var formEntries: [YAMLEntry]
        var params: [YAMLEntry]
        if let formIndex, let entries = vars[formIndex].entries {
            formEntries = entries
            formName = entries["name"]?.scalarText ?? "form"
            params = entries["params"]?.entries ?? []
        } else {
            formName = uniqueVariableName("form")
            formEntries = [YAMLEntry("name", .plain(formName)), YAMLEntry("type", .plain("form"))]
            params = []
        }
        var layout = params["layout"]?.scalarText ?? ""
        if !layout.contains("[[\(field)]]") {
            let line = "\(rawName.trimmingCharacters(in: .whitespaces)): [[\(field)]]"
            layout = layout.isEmpty ? line : layout + "\n" + line
        }
        params.set("layout", .string(layout))
        if let options = fieldOptions {
            var fields = params["fields"]?.entries ?? []
            fields.set(field, .mapping(options))
            params.set("fields", .mapping(fields))
        }
        formEntries.set("params", .mapping(params))
        if let formIndex { vars[formIndex] = .mapping(formEntries) } else { vars.append(.mapping(formEntries)) }
        return "{{\(formName).\(field)}}"
    }

    /// Converts a field label like "First Name" into an identifier like `first_name`.
    public static func fieldIdentifier(_ name: String) -> String {
        let lowered = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                result.unicodeScalars.append(scalar)
            } else if !result.hasSuffix("_") {
                result += "_"
            }
        }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return result.isEmpty ? "field" : result
    }

    /// Removes a variable and every `{{reference}}` to it in the content.
    public mutating func removeVariable(at index: Int) {
        guard vars.indices.contains(index) else { return }
        let name = vars[index]["name"]?.scalarText
        vars.remove(at: index)
        guard let name else { return }
        for range in Self.referenceRanges(of: name, in: content).reversed() {
            content.removeSubrange(range)
        }
    }
}
