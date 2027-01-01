import Cocoa
import FlutterMacOS

@MainActor
final class TrayPopoverController: NSObject {
    private var statusItem: NSStatusItem?
    private weak var mainWindow: NSWindow?

    private(set) var isTrayVisible: Bool = false
    var suppressAutoHide: Bool = false

    var onVisibilityChanged: ((Bool) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onLock: (() -> Void)?
    var onRequestQuitApp: (() -> Void)?

    private let trayWidth: CGFloat = 400
    private let preferredTrayHeight: CGFloat = 720

    private func resolvedTraySize(for screen: NSScreen?) -> NSSize {
        let maxHeight = (screen?.visibleFrame.height ?? 800) - 24
        let height = min(preferredTrayHeight, max(540, maxHeight))
        return NSSize(width: trayWidth, height: height)
    }

    func setup(mainWindow: NSWindow) {
        self.mainWindow = mainWindow
        configureTrayWindowAppearance(mainWindow)
        mainWindow.orderOut(nil)
        isTrayVisible = false
        setupStatusItem()
    }

    private func configureTrayWindowAppearance(_ win: NSWindow) {
        win.animationBehavior = .none
        win.minSize = NSSize(width: trayWidth, height: 540)
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.styleMask = [.borderless]
        win.level = .popUpMenu
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true

        if let contentView = win.contentView {
            contentView.wantsLayer = true
            contentView.layer?.cornerRadius = 14
            contentView.layer?.masksToBounds = true
            contentView.layer?.borderWidth = 0
        }
    }

    private func setupStatusItem() {
        let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "Monero.com"

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let trayIcon = NSImage(named: "TrayIcon") {
                trayIcon.isTemplate = true
                trayIcon.size = NSSize(width: 18, height: 18)
                button.image = trayIcon
            } else {
                button.title = "M"
            }
            button.toolTip = appName
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            // Use leftMouseDown so clicking the icon while open toggles cleanly without resignKey bounce
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            toggleTray()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            toggleTray()
        }
    }

    func toggleTray() {
        if isTrayVisible {
            hideTray()
        } else {
            showTray()
        }
    }

    func showTray() {
        guard let win = mainWindow else { return }

        let wasVisible = isTrayVisible
        configureTrayWindowAppearance(win)
        positionWindowUnderStatusItem(win)

        isTrayVisible = true
        win.makeKeyAndOrderFront(nil)
        if let flutterView = win.contentViewController?.view {
            win.makeFirstResponder(flutterView)
        }
        NSApp.activate(ignoringOtherApps: true)

        if !wasVisible {
            onVisibilityChanged?(true)
        }
    }

    func hideTray() {
        guard isTrayVisible, let win = mainWindow else { return }
        isTrayVisible = false
        win.orderOut(nil)
        onVisibilityChanged?(false)
    }

    func refocusIfVisible() {
        guard isTrayVisible, let win = mainWindow else { return }
        win.makeKeyAndOrderFront(nil)
        if let flutterView = win.contentViewController?.view {
            win.makeFirstResponder(flutterView)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func handleWindowResignKey() {
        guard isTrayVisible, let win = mainWindow else { return }
        if suppressAutoHide || win.attachedSheet != nil || NSApp.modalWindow != nil {
            return
        }
        hideTray()
    }

    private func positionWindowUnderStatusItem(_ win: NSWindow) {
        // Use the actual mouse location so multi-monitor clicks always open on the clicked monitor
        let mouseLoc = NSEvent.mouseLocation
        let clickedScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) })
            ?? statusItem?.button?.window?.screen
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visibleFrame = clickedScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = resolvedTraySize(for: clickedScreen)

        var anchorX = visibleFrame.maxX - size.width / 2 - 12
        // If mouse is near the top menu bar of the clicked screen, center popover under the clicked icon
        if let screenFrame = clickedScreen?.frame, mouseLoc.y >= visibleFrame.maxY - 10 && mouseLoc.y <= screenFrame.maxY + 2 {
            anchorX = mouseLoc.x
        } else if let button = statusItem?.button,
                  let buttonWindow = button.window {
            let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if buttonRect.minY > visibleFrame.minY + 200 && NSMouseInRect(NSPoint(x: buttonRect.midX, y: buttonRect.midY), clickedScreen?.frame ?? visibleFrame, false) {
                anchorX = buttonRect.midX
            }
        }

        let minX = visibleFrame.minX + 8
        let maxX = visibleFrame.maxX - size.width - 8
        let x = min(max(anchorX - size.width / 2, minX), maxX)
        let y = max(visibleFrame.maxY - size.height - 6, visibleFrame.minY + 8)

        win.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func showContextMenu() {
        let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "Monero.com"

        let menu = NSMenu()

        let openItem = NSMenuItem(
            title: isTrayVisible ? "Hide \(appName)" : "Open \(appName)",
            action: #selector(menuToggleTray),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(
            title: "Settings",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let lockItem = NSMenuItem(
            title: "Lock",
            action: #selector(menuLock),
            keyEquivalent: "l"
        )
        lockItem.target = self
        menu.addItem(lockItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit \(appName)",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        // Assign menu temporarily and performClick so AppKit anchors natively with zero clipping
        if let item = statusItem {
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        }
    }

    @objc private func menuToggleTray() {
        toggleTray()
    }

    @objc private func menuOpenSettings() {
        showTray()
        onOpenSettings?()
    }

    @objc private func menuLock() {
        onLock?()
    }

    @objc private func menuQuit() {
        onRequestQuitApp?()
    }
}
