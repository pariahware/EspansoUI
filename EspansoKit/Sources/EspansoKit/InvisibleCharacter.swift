/// Characters the editor can mark with a symbol. The symbols are only drawn; they are never
/// part of the text.
public enum InvisibleCharacter: UInt16, CaseIterable, Sendable {
    case tab = 0x09
    case lineFeed = 0x0A
    case carriageReturn = 0x0D

    public var symbol: String {
        switch self {
        case .tab: "→"
        case .lineFeed: "⏎"
        case .carriageReturn: "␍"
        }
    }

    /// The UTF-16 offsets of invisible characters. A CRLF pair yields two entries, even though
    /// Swift treats it as one `Character`.
    public static func occurrences(in text: String) -> [(offset: Int, character: InvisibleCharacter)] {
        text.utf16.enumerated().compactMap { offset, unit in
            InvisibleCharacter(rawValue: unit).map { (offset, $0) }
        }
    }
}
