import AppKit
import SwiftUI

/// Small card in the top-right corner that confirms a bookmark: its own soft sound and the time.
/// Rozmova's windows are left out of the screen recording, and the panel never takes focus.
@MainActor
final class MarkHUD {
    private var panel: NSPanel?
    private var hideTimer: Timer?
    private let sound = Bundle.main.url(forResource: "mark", withExtension: "wav")
        .flatMap { NSSound(contentsOf: $0, byReference: false) }

    func show(at seconds: Double) {
        sound?.stop()
        sound?.play()

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let content = NSHostingView(rootView: MarkHUDView(time: Timecode.short(seconds)))
        panel.contentView = content
        let size = content.fittingSize
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        panel.setFrame(NSRect(x: visible.maxX - size.width - 12, y: visible.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.invalidateShadow()

        hideTimer?.invalidate()
        let timer = Timer(timeInterval: 1.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel?.orderOut(nil) }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        return panel
    }
}

private struct MarkHUDView: View {
    let time: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bookmark.fill").foregroundStyle(.orange)
            Text(tr("Позначено · \(time)", "Marked · \(time)")).font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
