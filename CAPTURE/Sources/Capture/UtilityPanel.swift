import AppKit

/// A window that takes the keyboard while the app underneath stays active, so
/// that closing it gives the keyboard straight back.
class UtilityPanel: NSPanel {
    /// While one panel leaves, AppKit would hand the keyboard to another of
    /// CAPTURE's windows instead of the app being used.
    private static var leaving = false
    /// The last other application in front, for the rare moments CAPTURE itself
    /// becomes active (save and open dialogs).
    private static var previousApp: NSRunningApplication?

    private weak var returnTo: UtilityPanel?
    /// Something else, like the emoji picker, took the keyboard and gave it
    /// back. macOS then forgets which app to return it to.
    private var interrupted = false

    init(size: NSSize, style: NSWindow.StyleMask = []) {
        let base: NSWindow.StyleMask = [.titled, .fullSizeContentView, .nonactivatingPanel]
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: base.union(style),
                   backing: .buffered, defer: false)
        title = "CAPTURE"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = Style.background
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = false
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        for b in [.miniaturizeButton, .zoomButton] as [NSWindow.ButtonType] { standardWindowButton(b)?.isHidden = true }
    }

    override var canBecomeKey: Bool { !Self.leaving }
    override var canBecomeMain: Bool { false }

    static var mouseScreen: NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    static func trackActiveApp() {
        previousApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let app, app != .current { previousApp = app }
        }
    }

    func present() {
        if !isKeyWindow { returnTo = NSApp.keyWindow as? UtilityPanel }
        orderFrontRegardless()
        makeKey()
        interrupted = false
        // Lending the keyboard to one of CAPTURE's own windows is no interruption.
        returnTo?.interrupted = false
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { interrupted = true }
    }

    func dismiss() {
        guard isVisible else { return }
        let hadKeyboard = isKeyWindow
        let next = hadKeyboard ? returnTo.flatMap { $0.isVisible ? $0 : nil } : nil
        returnTo = nil
        Self.leaving = true
        orderOut(nil)
        Self.leaving = false
        if let next {
            next.makeKey()
        } else if Self.isFrontmost {
            Self.handOver()
        } else if hadKeyboard && interrupted {
            // The app underneath counts as active already, so activating it
            // would do nothing. Come forward for an instant, then step back.
            NSRunningApplication.current.activate(options: .activateIgnoringOtherApps)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                if !(NSApp.keyWindow is UtilityPanel) { Self.handOver() }
            }
        }
    }

    /// NSApp.isActive is also true while a panel merely has the keyboard.
    private static var isFrontmost: Bool { NSWorkspace.shared.frontmostApplication == .current }

    private static func handOver() {
        guard let app = previousApp else { return }
        if #available(macOS 14, *) { NSApp.yieldActivation(to: app) }
        app.activate()
    }

    // Every way of closing goes through dismiss.
    override func performClose(_ sender: Any?) { dismiss() }
    override func close() { dismiss() }
    override func cancelOperation(_ sender: Any?) { dismiss() }

    // MARK: Undo

    /// What is left to undo once the text being edited has nothing more.
    func undoOutsideText() {}

    private var textUndo: UndoManager? { (firstResponder as? NSTextView)?.undoManager }
    @objc func undo(_ sender: Any?) {
        if let u = textUndo, u.canUndo { u.undo() } else { undoOutsideText() }
    }
    @objc func redo(_ sender: Any?) {
        if let u = textUndo, u.canRedo { u.redo() }
    }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(undo(_:)) || item.action == #selector(redo(_:)) { return true }
        return super.validateMenuItem(item)
    }
}
