import AppKit
import SwiftUI

/// Menu bar signs: the two bubbles of the app icon in the brand violet, drawn from SVG in an
/// 18-point box. Not template images: each picks a lighter violet on a dark menu bar and a deeper
/// one on a light bar. Recording adds a red dot, processing punches three holes in the front bubble.
enum StatusIcons {
    private static let back = "M2 4.2A2.2 2.2 0 0 1 4.2 2h5.6A2.2 2.2 0 0 1 12 4.2V5H8.2A3.2 3.2 0 0 0 5 8.2V10l-1.6 1.4V9.5A2.2 2.2 0 0 1 2 7.4z"
    private static let front = "M6.4 8.6a2.2 2.2 0 0 1 2.2-2.2h5.2A2.2 2.2 0 0 1 16 8.6v3a2.2 2.2 0 0 1-1.4 2.05V16l-2.4-2.2H8.6a2.2 2.2 0 0 1-2.2-2.2z"
    private static let dots = [8.7, 11.2, 13.7]
        .map { "M\($0 - 0.9) 10.1a0.9 0.9 0 1 0 1.8 0a0.9 0.9 0 1 0-1.8 0z" }.joined()

    static let idle = make(front)
    static let processing = make(front + dots)
    static let recording = make(front, recordingDot: true)
    /// The plain shape for the windows, which colour it themselves.
    static let mark: NSImage = {
        let image = bubbles(front, color: "#000000")
        image.isTemplate = true
        return image
    }()

    private static func make(_ frontPath: String, recordingDot: Bool = false) -> NSImage {
        let onDark = bubbles(frontPath, color: "#a78bfa")
        let onLight = bubbles(frontPath, color: "#7c5cf0")
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            (dark ? onDark : onLight).draw(in: rect)
            if recordingDot {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: 12.6, y: 12.6, width: 5.4, height: 5.4)).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func bubbles(_ frontPath: String, color: String) -> NSImage {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 18 18">\
            <path d="\(back)" fill="\(color)" fill-opacity="0.55"/>\
            <path d="\(frontPath)" fill="\(color)" fill-rule="evenodd"/></svg>
            """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.size = NSSize(width: 18, height: 18)
        return image
    }
}

/// The same sign inside the windows; takes the foreground colour.
struct BrandMark: View {
    var size: CGFloat = 22

    var body: some View {
        Image(nsImage: StatusIcons.mark)
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
