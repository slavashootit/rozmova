import AppKit

/// Rozmova lives in the menu bar, but while one of its windows is open it behaves like a normal
/// app: Dock icon, Cmd+Tab, a main menu with Cmd+W. When the last such window closes it goes back
/// to the menu bar only. The "record?" prompt panel doesn't count: it must not pull the app forward.
@MainActor
enum DockPresence {
    private static var windows: [NSWindow] = []
    private static var observers: [NSObjectProtocol] = []

    /// Call right before showing a window that should bring the Dock icon.
    static func show(_ window: NSWindow) {
        if !windows.contains(where: { $0 === window }) {
            windows.append(window)
            let observer = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                // willClose fires before the window is hidden: decide once it is gone.
                DispatchQueue.main.async { MainActor.assumeIsolated { update() } }
            }
            observers.append(observer)
        }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            // A menu-bar app switched to .regular often gets a blank Dock tile; set it explicitly.
            if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
               let icon = NSImage(contentsOf: url) {
                NSApp.applicationIconImage = icon
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Windows still open, minimized ones included.
    static var openWindows: [NSWindow] {
        windows.filter { $0.isVisible || $0.isMiniaturized }
    }

    private static func update() {
        if openWindows.isEmpty, NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    /// The main menu shown while the app is in the Dock: app menu, Edit (copy, select all)
    /// and Window with Close (Cmd+W) and Minimize (Cmd+M).
    static func installMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: tr("Сховати Rozmova", "Hide Rozmova"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: tr("Сховати інші", "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: tr("Показати всі", "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Вийти з Rozmova", "Quit Rozmova"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, title: "Rozmova", to: main)

        let edit = NSMenu(title: tr("Редагування", "Edit"))
        edit.addItem(withTitle: tr("Скасувати", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: tr("Повторити", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("Вирізати", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Копіювати", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Вставити", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Виділити все", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(edit, title: tr("Редагування", "Edit"), to: main)

        let window = NSMenu(title: tr("Вікно", "Window"))
        window.addItem(withTitle: tr("Закрити", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: tr("Згорнути", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: tr("Масштабувати", "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        add(window, title: tr("Вікно", "Window"), to: main)
        NSApp.windowsMenu = window

        NSApp.mainMenu = main
    }

    private static func add(_ submenu: NSMenu, title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        main.addItem(item)
    }
}
