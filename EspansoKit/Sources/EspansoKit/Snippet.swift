import Foundation

/// The kind of content an Espanso match expands to. Each case maps to the YAML key that holds it.
public enum ContentKind: String, CaseIterable, Identifiable, Sendable {
    case plainText = "replace"
    case markdown = "markdown"
    case html = "html"
    case imagePath = "image_path"
    case form = "form"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .plainText: "Plain Text"
        case .markdown: "Markdown"
        case .html: "HTML"
        case .imagePath: "Image File Path"
        case .form: "Form"
        }
    }
}

/// How the abbreviation is matched against what the user types.
public enum TriggerKind: String, CaseIterable, Identifiable, Sendable {
    case trigger
    case regex

    public var id: String { rawValue }
}

/// One Espanso match, shown as a snippet in the UI.
///
/// Keys the UI edits are stored as typed properties. Everything else is preserved in
/// `extraEntries`, and `keyOrder` remembers the original key order so that saving a file
/// produces minimal diffs.
public struct Snippet: Identifiable, Equatable, Sendable {
    public var id = UUID()

    /// Abbreviations. Written as `trigger:` when there is exactly one, otherwise `triggers:`.
    public var triggers: [String] = []
    /// A regex trigger (`regex:`). When set, `triggers` is normally empty.
    public var regex: String?
    public var label: String?
    public var contentKind: ContentKind = .plainText
    public var content: String = ""
    /// `word: true` - only expand when the abbreviation is a whole word.
    public var word: Bool?
    /// `propagate_case: true` - adapt the expansion's case to the typed abbreviation.
    public var propagateCase: Bool?
    /// The `vars:` list, kept as raw YAML.
    public var vars: [YAMLValue] = []
    /// Keys the app does not model, in their original order.
    public var extraEntries: [YAMLEntry] = []
    /// Comment lines (each starting with `#`) written just above this match.
    public var leadingComments: [String] = []
    /// Original key order, used when writing the match back out.
    public var keyOrder: [String] = []

    public init() {}

    public init(trigger: String, content: String, label: String? = nil) {
        self.triggers = [trigger]
        self.content = content
        self.label = label
    }

    /// The first trigger, or the regex. Shown as the abbreviation badge.
    public var primaryAbbreviation: String {
        if let regex, triggers.isEmpty { return regex }
        return triggers.first ?? ""
    }

    public var triggerKind: TriggerKind { regex != nil && triggers.isEmpty ? .regex : .trigger }

    /// The name shown in the snippet list.
    public var displayName: String {
        if let label, !label.isEmpty { return label }
        let abbreviation = primaryAbbreviation
        return abbreviation.isEmpty ? "Untitled Snippet" : abbreviation
    }

    /// Semantic equality ignoring the identity used by the UI.
    public func hasSameContent(as other: Snippet) -> Bool {
        var copy = other
        copy.id = id
        return self == copy
    }
}

// MARK: - YAML conversion

extension Snippet {
    static let modeledKeys: Set<String> = Set(["trigger", "triggers", "regex", "label", "word", "propagate_case", "vars"])
        .union(ContentKind.allCases.map(\.rawValue))

    /// Builds a snippet from one entry of a `matches:` list.
    init(yaml: YAMLValue, leadingComments: [String] = []) {
        self.init()
        self.leadingComments = leadingComments
        guard let entries = yaml.entries else {
            // Not a mapping; keep it untouched so it is written back as-is.
            extraEntries = [YAMLEntry("__raw__", yaml)]
            return
        }
        keyOrder = entries.map(\.key)
        var foundContent = false
        for entry in entries {
            switch (entry.key, entry.value) {
            case ("trigger", let value) where value.scalarText != nil:
                triggers = [value.scalarText!]
            case ("triggers", .sequence(let items)) where items.allSatisfy({ $0.scalarText != nil }):
                triggers = items.compactMap(\.scalarText)
            case ("regex", let value) where value.scalarText != nil:
                regex = value.scalarText
            case ("label", let value) where value.scalarText != nil:
                label = value.scalarText
            case ("word", let value) where value.boolValue != nil:
                word = value.boolValue
            case ("propagate_case", let value) where value.boolValue != nil:
                propagateCase = value.boolValue
            case ("vars", .sequence(let items)):
                vars = items
            case (let key, let value) where !foundContent && ContentKind(rawValue: key) != nil && value.scalarText != nil:
                contentKind = ContentKind(rawValue: key)!
                content = value.scalarText!
                foundContent = true
            default:
                extraEntries.append(entry)
            }
        }
    }

    /// The YAML mapping for this snippet.
    public var yamlValue: YAMLValue {
        if extraEntries.count == 1, extraEntries[0].key == "__raw__" {
            return extraEntries[0].value
        }
        var modeled: [String: YAMLValue] = [:]
        if triggers.count == 1 {
            modeled["trigger"] = .string(triggers[0])
        } else if triggers.count > 1 {
            modeled["triggers"] = .sequence(triggers.map { .string($0) })
        }
        if let regex { modeled["regex"] = .string(regex) }
        modeled[contentKind.rawValue] = .string(content)
        if let label, !label.isEmpty { modeled["label"] = .string(label) }
        if let word { modeled["word"] = .bool(word) }
        if let propagateCase { modeled["propagate_case"] = .bool(propagateCase) }
        if !vars.isEmpty { modeled["vars"] = .sequence(vars) }

        let extras = Dictionary(extraEntries.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        var result: [YAMLEntry] = []
        var written = Set<String>()

        func emit(_ key: String) {
            guard !written.contains(key) else { return }
            if let value = modeled[key] ?? extras[key] {
                result.append(YAMLEntry(key, value))
                written.insert(key)
            }
        }

        // Keys in their original order first. "trigger" and "triggers" are interchangeable,
        // as are the content keys, so an existing position is reused when the form changes.
        for key in keyOrder {
            if key == "trigger" || key == "triggers" {
                emit("trigger"); emit("triggers")
            } else if ContentKind(rawValue: key) != nil {
                emit(contentKind.rawValue)
            } else {
                emit(key)
            }
        }
        let canonicalOrder = ["trigger", "triggers", "regex", contentKind.rawValue, "label", "word", "propagate_case", "vars"]
        for key in canonicalOrder { emit(key) }
        for entry in extraEntries { emit(entry.key) }
        return .mapping(result)
    }
}
