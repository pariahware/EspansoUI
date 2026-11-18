import Foundation
import Yams

/// A minimal, order-preserving YAML tree.
///
/// Espanso files contain keys this app does not model (for example `vars`, `filter_title`
/// or `form_fields`). They are kept as `YAMLValue`s so they survive a load/save round trip
/// unchanged.
public indirect enum YAMLValue: Equatable, Hashable, Sendable {
    /// A string scalar that was quoted or block-styled in the source (or created by this app).
    case string(String)
    /// A plain (unquoted) scalar, kept verbatim so that `true`, `42` or `~` keep their meaning.
    case plain(String)
    case sequence([YAMLValue])
    case mapping([YAMLEntry])

    /// The textual value of a scalar, regardless of its style.
    public var scalarText: String? {
        switch self {
        case .string(let s), .plain(let s): s
        default: nil
        }
    }

    /// Interprets the value as a YAML boolean (YAML 1.2 core schema, as used by Espanso).
    public var boolValue: Bool? {
        guard case .plain(let s) = self else { return nil }
        switch s {
        case "true", "True", "TRUE": return true
        case "false", "False", "FALSE": return false
        default: return nil
        }
    }

    public var entries: [YAMLEntry]? {
        if case .mapping(let e) = self { return e }
        return nil
    }

    public var items: [YAMLValue]? {
        if case .sequence(let i) = self { return i }
        return nil
    }

    /// Looks up a key in a mapping.
    public subscript(key: String) -> YAMLValue? {
        entries?.first { $0.key == key }?.value
    }

    public static func bool(_ value: Bool) -> YAMLValue { .plain(value ? "true" : "false") }

    /// Every scalar's text in this tree, depth first.
    public var allScalarTexts: [String] {
        switch self {
        case .string(let s), .plain(let s): [s]
        case .sequence(let items): items.flatMap(\.allScalarTexts)
        case .mapping(let entries): entries.flatMap(\.value.allScalarTexts)
        }
    }
}

public struct YAMLEntry: Equatable, Hashable, Sendable {
    public var key: String
    public var value: YAMLValue

    public init(_ key: String, _ value: YAMLValue) {
        self.key = key
        self.value = value
    }
}

public extension Array where Element == YAMLEntry {
    /// Sets `key` to `value`, keeping the key's position if it already exists, or appending it.
    /// Passing `nil` removes the key.
    mutating func set(_ key: String, _ value: YAMLValue?) {
        if let index = firstIndex(where: { $0.key == key }) {
            if let value { self[index].value = value } else { remove(at: index) }
        } else if let value {
            append(YAMLEntry(key, value))
        }
    }

    subscript(key: String) -> YAMLValue? {
        first { $0.key == key }?.value
    }
}

public enum YAMLConversionError: LocalizedError, Equatable {
    case unsupportedAlias(line: Int)
    case nonScalarKey(line: Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedAlias(let line):
            "YAML anchors and aliases are not supported (line \(line)). Edit this file in a text editor."
        case .nonScalarKey(let line):
            "Complex mapping keys are not supported (line \(line))."
        }
    }
}

extension YAMLValue {
    init(node: Node) throws {
        switch node {
        case .scalar(let scalar):
            self = scalar.style == .plain ? .plain(scalar.string) : .string(scalar.string)
        case .sequence(let sequence):
            self = .sequence(try sequence.map { try YAMLValue(node: $0) })
        case .mapping(let mapping):
            self = .mapping(try mapping.map { pair in
                guard case .scalar(let key) = pair.key else {
                    throw YAMLConversionError.nonScalarKey(line: pair.key.mark?.line ?? 0)
                }
                return YAMLEntry(key.string, try YAMLValue(node: pair.value))
            })
        case .alias(let alias):
            throw YAMLConversionError.unsupportedAlias(line: alias.mark?.line ?? 0)
        }
    }
}
