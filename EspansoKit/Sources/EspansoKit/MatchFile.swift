import Foundation
import Yams

/// One YAML file in Espanso's `match` folder, shown as a group of snippets.
public struct MatchFile: Equatable, Sendable {
    /// Comment and blank lines at the top of the file, written back verbatim.
    public var headerLines: [String] = []
    /// Top-level keys other than `matches` (for example `imports` or `global_vars`), in order.
    /// An entry with the key `matches` marks where the matches list goes.
    public var topLevel: [YAMLEntry] = []
    public var matches: [Snippet] = []
    /// Comment lines after the last match.
    public var trailingComments: [String] = []

    public init() {}

    /// Semantic equality that ignores the UUIDs the UI assigns to snippets.
    public func hasSameContent(as other: MatchFile) -> Bool {
        headerLines == other.headerLines
            && topLevel == other.topLevel
            && trailingComments == other.trailingComments
            && matches.count == other.matches.count
            && zip(matches, other.matches).allSatisfy { $0.hasSameContent(as: $1) }
    }
}

public enum MatchFileError: LocalizedError {
    case notAMapping
    case matchesNotAList
    case roundTripMismatch

    public var errorDescription: String? {
        switch self {
        case .notAMapping: "The file's top level is not a YAML mapping."
        case .matchesNotAList: "The file's \"matches\" key is not a list."
        case .roundTripMismatch:
            "The generated YAML did not read back identically, so the file was not saved to avoid losing data."
        }
    }
}

// MARK: - Parsing

extension MatchFile {
    public init(yaml text: String) throws {
        self.init()
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.components(separatedBy: "\n")

        headerLines = Array(lines.prefix { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed.hasPrefix("#")
        })
        while headerLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            headerLines.removeLast()
        }

        guard let root = try Yams.compose(yaml: text) else { return }
        guard case .mapping(let mapping) = root else { throw MatchFileError.notAMapping }

        for pair in mapping {
            guard case .scalar(let key) = pair.key else {
                throw YAMLConversionError.nonScalarKey(line: pair.key.mark?.line ?? 0)
            }
            guard key.string == "matches" else {
                topLevel.append(YAMLEntry(key.string, try YAMLValue(node: pair.value)))
                continue
            }
            topLevel.append(YAMLEntry("matches", .sequence([])))
            switch pair.value {
            case .sequence(let sequence):
                matches = try Self.parseMatches(Array(sequence), lines: lines, matchesKeyLine: key.mark?.line)
            case .scalar(let scalar) where scalar.style == .plain && ["", "~", "null"].contains(scalar.string):
                matches = []
            default:
                throw MatchFileError.matchesNotAList
            }
        }
    }

    private static func parseMatches(_ nodes: [Node], lines: [String], matchesKeyLine: Int?) throws -> [Snippet] {
        var result: [Snippet] = []
        // 0-based index of the first line that can hold comments for the next match.
        var floor = matchesKeyLine ?? 0
        for node in nodes {
            let startLine = (node.mark?.line ?? 1) - 1
            let dashColumn = leadingSpaces(lines[safe: startLine] ?? "")
            let comments = commentsAbove(line: startLine, floor: floor, maxIndent: dashColumn, lines: lines)
            result.append(Snippet(yaml: try YAMLValue(node: node), leadingComments: comments))
            floor = startLine + 1
        }
        return result
    }

    /// Comment lines directly above `line` (skipping blank lines), indented no deeper than the
    /// list's dash. Deeper lines may belong to a block scalar of the previous match.
    private static func commentsAbove(line: Int, floor: Int, maxIndent: Int, lines: [String]) -> [String] {
        var collected: [String] = []
        var index = line - 1
        while index >= floor {
            let raw = lines[index]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index -= 1
                continue
            }
            guard trimmed.hasPrefix("#"), leadingSpaces(raw) <= maxIndent else { break }
            collected.append(trimmed)
            index -= 1
        }
        return collected.reversed()
    }

    static func leadingSpaces(_ line: String) -> Int {
        line.prefix { $0 == " " }.count
    }
}

extension MatchFile {
    /// Finds trailing comments: comment lines at the end of the file, indented no deeper than
    /// the matches list.
    fileprivate mutating func extractTrailingComments(from lines: [String]) {
        guard !matches.isEmpty else { return }
        var collected: [String] = []
        for raw in lines.reversed() {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            guard trimmed.hasPrefix("#"), MatchFile.leadingSpaces(raw) <= 2 else { break }
            collected.append(trimmed)
        }
        trailingComments = collected.reversed()
    }

    /// Parses a file and also captures comments after the final match.
    public static func parse(_ text: String) throws -> MatchFile {
        var file = try MatchFile(yaml: text)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        file.extractTrailingComments(from: lines)
        // A file made only of comments has no matches; its comments are already the header.
        if file.topLevel.isEmpty { file.trailingComments = [] }
        return file
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Writing

extension MatchFile {
    /// Serializes the file to YAML.
    public func yamlText() -> String {
        var out = ""
        for line in headerLines { out += line + "\n" }
        if !headerLines.isEmpty { out += "\n" }

        var entries = topLevel
        if !entries.contains(where: { $0.key == "matches" }) {
            entries.append(YAMLEntry("matches", .sequence([])))
        }
        for entry in entries {
            if entry.key == "matches" {
                writeMatches(into: &out)
            } else {
                YAMLWriter.writeMapping([entry], indent: 0, into: &out)
            }
        }
        if !trailingComments.isEmpty {
            out += "\n"
            for comment in trailingComments { out += "  " + comment + "\n" }
        }
        return out
    }

    private func writeMatches(into out: inout String) {
        if matches.isEmpty {
            out += "matches: []\n"
            return
        }
        out += "matches:\n"
        for snippet in matches {
            if !snippet.leadingComments.isEmpty {
                out += "\n"
                for comment in snippet.leadingComments { out += "  " + comment + "\n" }
            }
            switch snippet.yamlValue {
            case .mapping(let entries) where !entries.isEmpty:
                YAMLWriter.writeMapping(entries, indent: 4, firstLinePrefix: "  - ", into: &out)
            case let other:
                YAMLWriter.writeSequence([other], indent: 2, into: &out)
            }
        }
    }

    /// Serializes the file and verifies that the result parses back to the same content.
    public func verifiedYAMLText() throws -> String {
        let text = yamlText()
        let reparsed = try MatchFile.parse(text)
        guard reparsed.semanticallyEquals(self) else { throw MatchFileError.roundTripMismatch }
        return text
    }

    /// Compares what Espanso will see plus comments, ignoring key order and UI identity.
    func semanticallyEquals(_ other: MatchFile) -> Bool {
        func normalized(_ file: MatchFile) -> [YAMLValue] { file.matches.map(\.yamlValue) }
        return normalized(self) == normalized(other)
            && topLevel.filter { $0.key != "matches" } == other.topLevel.filter { $0.key != "matches" }
            && matches.map(\.leadingComments) == other.matches.map(\.leadingComments)
    }
}

extension Snippet {
    /// This snippet as it appears in a `matches:` list, for previews.
    public var yamlText: String {
        var out = ""
        for comment in leadingComments { out += comment + "\n" }
        switch yamlValue {
        case .mapping(let entries) where !entries.isEmpty:
            YAMLWriter.writeMapping(entries, indent: 2, firstLinePrefix: "- ", into: &out)
        case let other:
            YAMLWriter.writeSequence([other], indent: 0, into: &out)
        }
        return out
    }
}
