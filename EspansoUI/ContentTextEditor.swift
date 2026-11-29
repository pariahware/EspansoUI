import AppKit
import EspansoKit
import SwiftUI

/// The snippet's text, in an `NSTextView` rather than a `TextEditor` so it can draw symbols over
/// line breaks and tabs. The symbols never become part of the text.
struct ContentTextEditor: NSViewRepresentable {
    static let showInvisiblesDefaultsKey = "showInvisibles"

    @Binding var text: String
    /// The selection, in UTF-16 units.
    @Binding var selection: NSRange
    /// Changing this moves keyboard focus to the editor.
    var focusRequest: Int
    /// Changing this discards typing undo steps (see `GroupDocument.reloadCount`).
    var reloadCount: Int
    var isMonospaced: Bool
    var showsInvisibles: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layoutManager = InvisiblesLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = NSTextView(frame: .zero, textContainer: container)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = .width
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.setAccessibilityLabel("Snippet content")
        textView.setAccessibilityHelp("Tab types a tab character. Press Control-Tab to move to the next field.")
        textView.toolTip = "Press Control-Tab to move to the next field"
        textView.font = font
        textView.textColor = .textColor
        textView.string = text
        textView.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.isUpdating = true
        defer { coordinator.isUpdating = false }

        // AppKit's typing undo stores text ranges and throws if they no longer fit, so it can't
        // outlive a reload.
        if coordinator.handledReloadCount != reloadCount {
            coordinator.handledReloadCount = reloadCount
            textView.breakUndoCoalescing()
            coordinator.discardTypingUndo(in: textView)
        }

        // Compared as NSString because Swift treats canonically equivalent strings as equal.
        // Text still being composed by an input method is left alone.
        if !textView.hasMarkedText(), !(textView.string as NSString).isEqual(to: text) {
            // Keeps later typing from joining an undo step recorded before this change.
            textView.breakUndoCoalescing()
            textView.string = text
            let length = (text as NSString).length
            let location = min(selection.location, length)
            textView.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        }
        if textView.font != font { textView.font = font }
        textView.isEditable = context.environment.isEnabled

        if let layoutManager = textView.layoutManager as? InvisiblesLayoutManager,
           layoutManager.showsInvisibles != showsInvisibles {
            layoutManager.showsInvisibles = showsInvisibles
            textView.needsDisplay = true
        }
        if coordinator.handledFocusRequest != focusRequest {
            coordinator.handledFocusRequest = focusRequest
            // Deferred because changing focus during a SwiftUI update is not allowed.
            DispatchQueue.main.async { [weak textView] in
                guard let textView else { return }
                textView.window?.makeFirstResponder(textView)
                textView.scrollRangeToVisible(textView.selectedRange())
            }
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.delegate = nil
        // Typing undo steps belong to this view's text, so they can't be used once it's gone.
        coordinator.discardTypingUndo(in: textView)
    }

    private var font: NSFont {
        let body = NSFont.preferredFont(forTextStyle: .body)
        return isMonospaced ? .monospacedSystemFont(ofSize: body.pointSize, weight: .regular) : body
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ContentTextEditor
        var isUpdating = false
        var handledFocusRequest: Int
        var handledReloadCount: Int
        /// Kept because the view has already left its window when it's dismantled.
        weak var undoManager: UndoManager?

        init(_ parent: ContentTextEditor) {
            self.parent = parent
            handledFocusRequest = parent.focusRequest
            handledReloadCount = parent.reloadCount
        }

        func discardTypingUndo(in textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            (textView.undoManager ?? undoManager)?.removeAllActions(withTarget: storage)
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            undoManager = textView.undoManager
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdating, let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            if parent.selection != range { parent.selection = range }
        }
    }
}

/// Draws a symbol where each line break and tab is, without changing the text or its layout.
nonisolated final class InvisiblesLayoutManager: NSLayoutManager {
    var showsInvisibles = false

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard showsInvisibles, let textStorage, glyphsToShow.length > 0 else { return }

        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let text = (textStorage.string as NSString).substring(with: characters)
        // Places the two symbols of a CRLF side by side.
        var previousReturn: (index: Int, end: CGFloat)?
        for (offset, character) in InvisibleCharacter.occurrences(in: text) {
            let index = characters.location + offset
            let glyph = glyphIndexForCharacter(at: index)
            let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let location = self.location(forGlyphAt: glyph)
            let font = textStorage.attribute(.font, at: index, effectiveRange: nil) as? NSFont
                ?? .preferredFont(forTextStyle: .body)
            // The ␍ glyph is two tiny letters, too small to read at the text's own size.
            let symbolFont = character == .carriageReturn
                ? NSFont(descriptor: font.fontDescriptor, size: font.pointSize * 1.6) ?? font
                : font
            let symbol = NSAttributedString(
                string: character.symbol,
                attributes: [.font: symbolFont, .foregroundColor: NSColor.secondaryLabelColor]
            )
            // On an empty line, TextKit reports the bottom of the line instead of the baseline.
            let isEmptyLine = location.x <= line.minX + (textContainers.first?.lineFragmentPadding ?? 0)
            let baseline = isEmptyLine ? defaultBaselineOffset(for: font) : location.y
            var point = NSPoint(x: origin.x + line.minX + location.x, y: origin.y + line.minY + baseline)
            if character == .lineFeed, let previousReturn, previousReturn.index == index - 1 {
                point.x = previousReturn.end
            }
            // Without .usesLineFragmentOrigin, the rect's origin is the baseline.
            symbol.draw(with: NSRect(origin: point, size: .zero), options: [])
            previousReturn = character == .carriageReturn ? (index, point.x + symbol.size().width) : nil
        }
    }
}
