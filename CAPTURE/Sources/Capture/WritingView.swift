import AppKit

/// Plain text, kept as typed. Return keeps, Shift + Return starts a new line,
/// Escape leaves.
final class WritingView: NSTextView {
    var onKeep: () -> Void = {}
    var onLeave: () -> Void = {}
    var onChange: () -> Void = {}
    var placeholder = ""
    private let ownUndo = UndoManager()

    /// The view inside a scroll view that takes the background of its window.
    static func make(font: NSFont) -> (NSScrollView, WritingView) {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0

        let v = WritingView(frame: .zero, textContainer: container)
        v.isVerticallyResizable = true
        v.autoresizingMask = .width
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        v.textContainerInset = .zero
        v.drawsBackground = false
        v.isRichText = false
        v.importsGraphics = false
        v.allowsUndo = true
        v.usesFindBar = false
        v.font = font
        v.textColor = Style.text
        v.insertionPointColor = Style.text
        v.selectedTextAttributes = [.backgroundColor: Style.selection]
        // Nothing may alter or act on the words.
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isAutomaticLinkDetectionEnabled = false
        v.isAutomaticDataDetectionEnabled = false
        v.isAutomaticTextCompletionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.isGrammarCheckingEnabled = false
        if #available(macOS 14, *) { v.inlinePredictionType = .no }
        if #available(macOS 15, *) { v.writingToolsBehavior = .none }
        scroll.documentView = v
        return (scroll, v)
    }

    override var undoManager: UndoManager? { ownUndo }

    /// Replaces everything, with no way back to the previous text.
    func start(with text: String) {
        string = text
        ownUndo.removeAllActions()
        setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
        needsDisplay = true
        onChange()
    }

    var textHeight: CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        layoutManager.ensureLayout(for: textContainer)
        return ceil(layoutManager.usedRect(for: textContainer).height)
    }

    override func didChangeText() {
        super.didChangeText()
        onChange()
    }

    // Not reached while an input method is composing: it uses these keys first.
    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { insertNewlineIgnoringFieldEditor(nil) } else { onKeep() }
        case #selector(cancelOperation(_:)): onLeave()
        default: super.doCommand(by: selector)
        }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty, let font else { return }
        placeholder.draw(at: textContainerOrigin, withAttributes: [.font: font, .foregroundColor: Style.muted])
    }
}
