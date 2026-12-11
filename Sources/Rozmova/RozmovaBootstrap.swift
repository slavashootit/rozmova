import AppKit

/// Public entry for the thin `Rozmova` executable (logic stays testable in this module).
public enum RozmovaBootstrap {
    @MainActor public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Menu bar only; DockPresence adds the Dock icon and main menu while a window is open.
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
