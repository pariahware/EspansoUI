import Foundation

/// Writes `YAMLValue` trees as block-style YAML in the style Espanso's own files use.
///
/// Strings are double-quoted, or written as literal blocks (`|2`) when they span several
/// lines. Plain scalars are written back verbatim.
enum YAMLWriter {
    static let indentStep = 2

    /// Writes the entries of a mapping at `indent`. `firstLinePrefix`, when given, replaces the
    /// indentation of the first line (used for `- ` sequence items).
    static func writeMapping(_ entries: [YAMLEntry], indent: Int, firstLinePrefix: String? = nil, into out: inout String) {
        for (index, entry) in entries.enumerated() {
            if index == 0, let firstLinePrefix {
                out += firstLinePrefix
            } else {
                out += String(repeating: " ", count: indent)
            }
            out += key(entry.key) + ":"
            writeValue(entry.value, parentIndent: indent, into: &out)
        }
    }

    /// Writes a value that follows `key:` (the cursor sits right after the colon).
    private static func writeValue(_ value: YAMLValue, parentIndent: Int, into out: inout String) {
        switch value {
        case .string(let s):
            if let block = literalBlock(s, contentIndent: parentIndent + indentStep) {
                out += " " + block
            } else {
                out += " " + quoted(s) + "\n"
            }
        case .plain(let s):
            out += " " + plainOrQuoted(s) + "\n"
        case .sequence(let items):
            if items.isEmpty {
                out += " []\n"
            } else {
                out += "\n"
                writeSequence(items, indent: parentIndent + indentStep, into: &out)
            }
        case .mapping(let entries):
            if entries.isEmpty {
                out += " {}\n"
            } else {
                out += "\n"
                writeMapping(entries, indent: parentIndent + indentStep, into: &out)
            }
        }
    }

    static func writeSequence(_ items: [YAMLValue], indent: Int, into out: inout String) {
        let pad = String(repeating: " ", count: indent)
        for item in items {
            switch item {
            case .mapping(let entries) where !entries.isEmpty:
                writeMapping(entries, indent: indent + indentStep, firstLinePrefix: pad + "- ", into: &out)
            case .sequence(let nested) where !nested.isEmpty:
                out += pad + "-\n"
                writeSequence(nested, indent: indent + indentStep, into: &out)
            case .mapping:
                out += pad + "- {}\n"
            case .sequence:
                out += pad + "- []\n"
            case .string(let s):
                // Block scalars inside sequences are avoided; quoting is always unambiguous.
                out += pad + "- " + quoted(s) + "\n"
            case .plain(let s):
                out += pad + "- " + plainOrQuoted(s) + "\n"
            }
        }
    }

    // MARK: Scalars

    /// A literal block scalar header plus body, or nil if the string is better quoted.
    static func literalBlock(_ s: String, contentIndent: Int) -> String? {
        guard s.contains("\n") else { return nil }
        // Strings made only of whitespace, or containing characters that are not allowed
        // (or not preserved) inside block scalars, are quoted instead.
        guard s.contains(where: { !$0.isWhitespace }) else { return nil }
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x09: continue
            case 0x00...0x1F, 0x7F, 0x85, 0xFEFF, 0x2028, 0x2029: return nil
            default: continue
            }
        }
        var trailingNewlines = 0
        for character in s.reversed() {
            if character == "\n" { trailingNewlines += 1 } else { break }
        }
        let chomp: String
        var body = s
        switch trailingNewlines {
        case 0: chomp = "-"
        case 1: chomp = ""; body.removeLast()
        default: chomp = "+"; body.removeLast()
        }
        let pad = String(repeating: " ", count: contentIndent)
        var out = "|\(indentStep)\(chomp)\n"
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            out += line.isEmpty ? "\n" : pad + line + "\n"
        }
        return out
    }

    static func quoted(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\r": out += "\\r"
            default:
                switch scalar.value {
                case 0x00...0x1F, 0x7F, 0x85, 0xFEFF, 0x2028, 0x2029:
                    out += String(format: "\\u%04X", scalar.value)
                default:
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// Plain scalars come from the source file and are normally safe to write verbatim.
    static func plainOrQuoted(_ s: String) -> String {
        if s.isEmpty || s.contains("\n") || s.contains(": ") || s.contains(" #") || s.hasSuffix(":") {
            return quoted(s)
        }
        return s
    }

    private static let reservedWords: Set<String> = [
        "true", "false", "yes", "no", "on", "off", "null", "~", "y", "n",
    ]

    static func key(_ k: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.")
        let isSimple = !k.isEmpty
            && k.unicodeScalars.allSatisfy { allowed.contains($0) }
            && !"-.0123456789".contains(k.first!)
            && !reservedWords.contains(k.lowercased())
        return isSimple ? k : quoted(k)
    }
}
