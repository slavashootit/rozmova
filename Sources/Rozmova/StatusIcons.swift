import AppKit
import SwiftUI

/// Menu bar signs: the two bubbles of the app icon, drawn from SVG in an 18-point box.
/// Idle and processing are template images (macOS recolours them); recording is painted violet,
/// because the menu bar ignores `contentTintColor`.
enum StatusIcons {
    private static let back = "M2 4.2A2.2 2.2 0 0 1 4.2 2h5.6A2.2 2.2 0 0 1 12 4.2V5H8.2A3.2 3.2 0 0 0 5 8.2V10l-1.6 1.4V9.5A2.2 2.2 0 0 1 2 7.4z"
    private static let front = "M6.4 8.6a2.2 2.2 0 0 1 2.2-2.2h5.2A2.2 2.2 0 0 1 16 8.6v3a2.2 2.2 0 0 1-1.4 2.05V16l-2.4-2.2H8.6a2.2 2.2 0 0 1-2.2-2.2z"
    /// Three holes in the front bubble while a recording is being transcribed.
    private static let dots = [8.7, 11.2, 13.7]
        .map { "M\($0 - 0.9) 10.1a0.9 0.9 0 1 0 1.8 0a0.9 0.9 0 1 0-1.8 0z" }.joined()

    static let idle = make(front, color: "#000000", template: true)
    static let processing = make(front + dots, color: "#000000", template: true)
    static let recording = make(front, color: "#a78bfa", template: false)

    private static func make(_ frontPath: String, color: String, template: Bool) -> NSImage {
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="18" height="18" viewBox="0 0 18 18">\
            <path d="\(back)" fill="\(color)" fill-opacity="0.55"/>\
            <path d="\(frontPath)" fill="\(color)" fill-rule="evenodd"/></svg>
            """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = template
        return image
    }
}

/// The same sign inside the windows; takes the foreground colour.
struct BrandMark: View {
    var size: CGFloat = 22

    var body: some View {
        Image(nsImage: StatusIcons.idle)
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
