import CoreGraphics

/// Where the history stands: along the right edge of one display, from the
/// menu bar down to the bottom of the screen. Coordinates count upwards, as AppKit has them.
public enum Sidebar {
    public static let width: CGFloat = 510

    public struct Display: Equatable, Sendable {
        public let frame: CGRect
        /// Without the menu bar and the Dock.
        public let visible: CGRect
        public let isBuiltIn: Bool
        public init(frame: CGRect, visible: CGRect, isBuiltIn: Bool) {
            self.frame = frame
            self.visible = visible
            self.isBuiltIn = isBuiltIn
        }
    }

    /// The external display furthest to the right, or the only display there is.
    public static func choose(_ displays: [Display]) -> Int? {
        let external = displays.indices.filter { !displays[$0].isBuiltIn }
        return (external.isEmpty ? Array(displays.indices) : external)
            .max { (displays[$0].frame.maxX, displays[$0].frame.maxY) < (displays[$1].frame.maxX, displays[$1].frame.maxY) }
    }

    /// Beside a Dock at the bottom, not above it. A Dock on the right keeps its place.
    public static func frame(on display: Display) -> CGRect {
        let visible = display.visible, w = min(width, visible.width)
        return CGRect(x: visible.maxX - w, y: display.frame.minY, width: w, height: visible.maxY - display.frame.minY)
    }
}
