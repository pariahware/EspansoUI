import Testing
@testable import EspansoKit

struct InvisibleCharacterTests {
    private func marks(_ text: String) -> [String] {
        InvisibleCharacter.occurrences(in: text).map { "\($0.offset)\($0.character.symbol)" }
    }

    @Test func marksLineBreaksAndTabs() {
        #expect(marks("a\tb\nc\r") == ["1→", "3⏎", "5␍"])
    }

    @Test func marksBothHalvesOfCRLF() {
        #expect(marks("a\r\nb") == ["1␍", "2⏎"])
    }

    @Test func offsetsAreUTF16() {
        #expect(marks("🎉\n") == ["2⏎"])
    }

    @Test func ignoresOrdinaryText() {
        #expect(marks("plain text, é — 中").isEmpty)
        #expect(marks("").isEmpty)
    }

    @Test func ignoresTypedEscapes() {
        #expect(marks("\\n\\r\\t").isEmpty)
    }
}
