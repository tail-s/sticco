import SwiftUI
import AppKit

/// The plain-text editor for a note's body. An AppKit text view rather than SwiftUI's TextEditor, for two reasons:
/// Return can continue a list after a Korean or Japanese input method has committed its text (the text view is told
/// "insert a line break" only then), and paragraphs keep the spacing of the rendered note, so text doesn't jump
/// when editing starts.
struct BodyEditor: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var color: NSColor
    /// System colors (selection, scroller) that suit the note's ink, whatever the Mac's appearance is.
    var surface: ColorScheme
    var showsScroller = true
    /// The gap between rendered lines (`NoteLinesView`).
    var paragraphSpacing: CGFloat = 5
    /// As tall as its text (never less than `minHeight`), for an editor inside a scroll view of its own.
    var growsWithText = false
    var minHeight: CGFloat = 0
    /// Esc, or the cursor leaving the editor.
    var onEnd: () -> Void

    /// Takes the keyboard as soon as it is on screen: the editor only exists while a note is being edited.
    final class TextView: NSTextView {
        private var wantsFocus = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard wantsFocus, window != nil else { return }
            wantsFocus = false
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
                self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
                self.scrollRangeToVisible(self.selectedRange())
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: BodyEditor
        /// What the text view is currently styled with, so restyling only happens when something changed.
        var styleKey = ""
        /// True while `updateNSView` puts the note's own text in: that is not an edit to pass back.
        var replacing = false

        init(_ parent: BodyEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, parent.text != view.string else { return }
            parent.text = view.string
        }

        /// Every change to the characters, including the ones `textDidChange` never hears about: undo and redo
        /// (TextKit 2 applies them straight to the storage) and a syllable an input method is still composing.
        func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
            guard mask.contains(.editedCharacters), !replacing else { return }
            let string = storage.string
            if parent.text != string { parent.text = string }
        }

        func textDidEndEditing(_ notification: Notification) {
            // Deferred: the cursor can leave because SwiftUI is already taking the editor away.
            DispatchQueue.main.async { [weak self] in self?.parent.onEnd() }
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEnd()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                let selection = view.selectedRange()
                guard selection.length == 0, let edit = ListContinuation.edit(in: view.string, at: selection.location) else { return false }
                // One insertion, so it is one step to undo and the binding hears about it like typing.
                view.insertText(edit.replacement, replacementRange: edit.range)
                return true
            default:
                return false
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = TextView(frame: .zero)
        view.delegate = context.coordinator
        view.textStorage?.delegate = context.coordinator
        view.isRichText = false
        view.usesFontPanel = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true
        view.string = text

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.documentView = view
        update(scroll, view, context.coordinator)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        // The note can change from elsewhere (the dashboard). Never replace the text under a Korean/Japanese composition.
        if view.string != text, !view.hasMarkedText() {
            let caret = min(view.selectedRange().location, (text as NSString).length)
            context.coordinator.replacing = true
            view.string = text
            context.coordinator.replacing = false
            // The undo steps refer to text that is gone now.
            if let storage = view.textStorage { view.undoManager?.removeAllActions(withTarget: storage) }
            view.setSelectedRange(NSRange(location: caret, length: 0))
            context.coordinator.styleKey = ""
        }
        update(scroll, view, context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard growsWithText, let width = proposal.width, width.isFinite, width > 0,
              let view = scroll.documentView as? NSTextView, let layout = view.textLayoutManager else { return nil }
        if view.frame.width != width { view.setFrameSize(NSSize(width: width, height: view.frame.height)) }
        layout.ensureLayout(for: layout.documentRange)
        return CGSize(width: width, height: max(minHeight, ceil(layout.usageBoundsForTextContainer.height)))
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        // Being removed makes the text view give up the keyboard; that is not the user ending the edit.
        (scroll.documentView as? NSTextView)?.delegate = nil
    }

    private func update(_ scroll: NSScrollView, _ view: NSTextView, _ coordinator: Coordinator) {
        if scroll.hasVerticalScroller != showsScroller { scroll.hasVerticalScroller = showsScroller }
        let key = "\(font.fontName)|\(font.pointSize)|\(color)|\(surface)|\(paragraphSpacing)"
        guard key != coordinator.styleKey, !view.hasMarkedText() else { return }
        coordinator.styleKey = key
        scroll.appearance = NSAppearance(named: surface == .dark ? .darkAqua : .aqua)
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = paragraphSpacing
        paragraph.lineSpacing = Self.lineGap(for: font)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        view.font = font
        view.textColor = color
        view.insertionPointColor = color
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = attributes
        if let storage = view.textStorage { storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length)) }
    }

    /// SwiftUI's Text sets some fonts' lines up to 1pt further apart than TextKit does. The difference is added back,
    /// so lines don't creep up one by one when editing starts. Measured once per font.
    private static var lineGaps: [String: CGFloat] = [:]
    private static func lineGap(for font: NSFont) -> CGFloat {
        let key = "\(font.fontName)|\(font.pointSize)"
        if let gap = lineGaps[key] { return gap }
        let rendered = NSHostingView(rootView: Text("H").font(Font(font as CTFont)).fixedSize()).fittingSize.height
        let gap = max(0, rendered - NSLayoutManager().defaultLineHeight(for: font))
        lineGaps[key] = gap
        return gap
    }
}
