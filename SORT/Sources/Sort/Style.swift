import SwiftUI

enum Style {
    static let background = grey(0x17), raised = grey(0x26), line = grey(0x30), strongLine = grey(0x4a)
    static let text = Color(red: 0xec / 255, green: 0xea / 255, blue: 0xe5 / 255)
    static let muted = Color(red: 0x9a / 255, green: 0x99 / 255, blue: 0x94 / 255)
    static let margin: CGFloat = 24
    static func grey(_ v: Double) -> Color { Color(red: v / 255, green: v / 255, blue: v / 255) }
}

extension Text {
    func plain(_ size: CGFloat = 14) -> some View { font(.system(size: size)).foregroundColor(Style.text) }
    func quiet(_ size: CGFloat = 13) -> some View { font(.system(size: size)).foregroundColor(Style.muted) }
}

struct Hairline: View { var body: some View { Style.line.frame(height: 1) } }

/// The rounded buttons: filled for the main action, outlined for the other.
struct Pill: ButtonStyle {
    var filled = true, wide = true, height: CGFloat = 36
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: height > 30 ? 14 : 13))
            .foregroundColor(enabled ? Style.text : Style.strongLine)
            .padding(.horizontal, height > 30 ? 20 : 12)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: height, maxHeight: height)
            .background(Capsule().fill(filled ? (hovered && enabled ? Style.line : Style.raised) : .clear))
            .overlay(Capsule().strokeBorder(filled ? .clear : (hovered && enabled ? Style.strongLine : Style.line)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
            .onHover { hovered = $0 }
    }
}

struct Quiet: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13))
            .foregroundColor(hovered && enabled ? Style.text : Style.muted)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

/// White disc with a dark tick, or an empty ring.
struct Tick: View {
    let on: Bool
    var some = false, round = false
    var body: some View {
        ZStack {
            Circle().fill(on || some ? Style.text : .clear)
            Circle().strokeBorder(on || some ? .clear : Style.strongLine)
            if round && on { Circle().fill(Style.background).frame(width: 6, height: 6) }
            else if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundColor(Style.background) }
            else if some { Style.background.frame(width: 8, height: 2) }
        }
        .frame(width: 18, height: 18)
    }
}

enum Mark {
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (y, w) in [(12.5, 13), (8.25, 9), (4, 5)] as [(CGFloat, CGFloat)] {
                NSBezierPath(roundedRect: NSRect(x: 2.5, y: y, width: w, height: 1.4), xRadius: 0.7, yRadius: 0.7).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SORT"
        return image
    }()
}
