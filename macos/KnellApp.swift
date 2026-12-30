import AppKit
import SwiftUI

@main
enum KnellApp {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let arguments = Array(CommandLine.arguments.dropFirst())
        if Command.handles(arguments) { Command.run(arguments) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let clicker = Clicker()
    private var panel: NSWindow?
    private var item: NSStatusItem?
    private let actionItem = NSMenuItem(title: "", action: #selector(primary), keyEquivalent: "r")
    private var permissionTimer: Timer?
    private var control: Control?
    private let arguments = CommandLine.arguments

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenus()
        let host = NSHostingView(rootView: Panel(clicker: clicker))
        host.safeAreaRegions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = "Knell"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(name: nil) { appearance in
            NSColor(
                white: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.073 : 0.976,
                alpha: 1)
        }
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.initialFirstResponder = nil
        window.center()
        if Installation.home == nil { window.setFrameAutosaveName("Knell") }
        window.delegate = self
        panel = window
        clicker.window = window

        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.target = self
        status.button?.action = #selector(statusPressed)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item = status
        clicker.stateChanged = { [weak self] in self?.updateStatus() }
        clicker.refreshAccess()
        updateStatus()
        observeSession()
        if arguments.contains("--background") {
            window.orderBack(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
        window.makeFirstResponder(nil)
        clicker.updates.launched(arguments)
        control = Control(clicker: clicker)
    }

    private func observeSession() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.activeSpaceDidChangeNotification,
        ] {
            center.addObserver(self, selector: #selector(interrupted), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(interrupted), name: Notification.Name("com.apple.screenIsLocked"),
            object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(interrupted),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    @objc private func interrupted(_ notification: Notification) { clicker.stop() }

    func applicationWillTerminate(_ notification: Notification) {
        control?.close()
        clicker.close()
        permissionTimer?.invalidate()
        if let item { NSStatusBar.system.removeStatusItem(item) }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    func applicationDidBecomeActive(_ notification: Notification) { clicker.refreshAccess() }
    func applicationDidHide(_ notification: Notification) { clicker.checkZones() }
    func applicationDidUnhide(_ notification: Notification) { clicker.checkZones() }
    func windowDidMove(_ notification: Notification) { clicker.checkZones() }
    func windowDidMiniaturize(_ notification: Notification) { clicker.checkZones() }
    func windowDidDeminiaturize(_ notification: Notification) { clicker.checkZones() }
    func windowWillClose(_ notification: Notification) { clicker.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return true
    }

    @objc private func show() {
        if clicker.busy { clicker.stop() }
        panel?.deminiaturize(nil)
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        clicker.refreshAccess()
    }

    @objc private func statusPressed() {
        if clicker.busy {
            clicker.stop()
        } else if NSApp.currentEvent?.type == .rightMouseUp, let item, let button = item.button {
            let menu = NSMenu()
            menu.addItem(command("Show Knell", #selector(show)))
            menu.addItem(command("Test Clicks", #selector(test)))
            menu.addItem(command(clicker.updates.menu, #selector(update)))
            menu.addItem(.separator())
            menu.addItem(
                command("Quit Knell", #selector(NSApplication.terminate(_:)), "q", responder: true))
            item.menu = menu
            button.performClick(nil)
            item.menu = nil
        } else {
            show()
        }
    }

    private func updateStatus() {
        if clicker.busy {
            item?.button?.image = NSImage(
                systemSymbolName: "stop.circle.fill",
                accessibilityDescription: "Stop Knell")
            item?.button?.contentTintColor = .systemOrange
            item?.button?.toolTip = "Stop Knell"
            actionItem.title = "Stop"
        } else {
            item?.button?.image = Mark.image(size: 19, template: true)
            item?.button?.contentTintColor = nil
            item?.button?.toolTip = "Show Knell"
            actionItem.title = clicker.access ? "Start in 3 Seconds" : "Open System Settings…"
        }
        if clicker.access {
            permissionTimer?.invalidate()
            permissionTimer = nil
        } else if permissionTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.panel?.isVisible == true else { return }
                    self.clicker.refreshAccess()
                }
            }
            timer.tolerance = 0.25
            RunLoop.main.add(timer, forMode: .common)
            permissionTimer = timer
        }
    }

    @objc private func primary() {
        if !clicker.busy { show() }
        clicker.action()
    }

    @objc private func test() {
        show()
        clicker.tryLocally()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(test) { return !clicker.busy && clicker.inputIssue == nil }
        if item.action == #selector(primary) {
            return clicker.busy || !clicker.access || clicker.inputIssue == nil
        }
        if item.action == #selector(update) {
            item.title = clicker.updates.menu
            return !clicker.busy && clicker.inputIssue == nil && !clicker.updates.working
        }
        return true
    }

    @objc private func update() {
        guard !clicker.locked else { return }
        show()
        let updates = clicker.updates
        switch updates.status {
        case .available: updates.install()
        case .ready: updates.restart()
        case .manual:
            if let url = updates.notes { NSWorkspace.shared.open(url) }
        default: updates.reveal()
        }
    }

    @objc private func about() {
        let link = NSAttributedString(
            string: "WLKR.SI ↗",
            attributes: [
                .link: URL(string: "https://wlkr.si") as Any,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: link])
        NSApp.activate()
    }

    @objc private func help() {
        show()
        let dialog = NSAlert()
        dialog.messageText = "Using Knell"
        dialog.informativeText = """
            Drag the scale or type a speed. Use the unit menu for slower intervals. Test sends clicks only inside Knell for up to three seconds.

            With \(clicker.permissionName) enabled, point at a target and press \(clicker.settings.shortcut.label). The Start button gives you three seconds to move there. Clicks follow the pointer.

            Press your shortcut again, click the menu bar stop icon, or move to the menu bar on any display to stop. Escape also stops a run when available.
            """
        dialog.addButton(withTitle: "Done")
        if let panel { dialog.beginSheetModal(for: panel) }
    }

    private func command(
        _ title: String, _ selector: Selector, _ key: String = "",
        responder: Bool = false
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        if !responder { item.target = self }
        return item
    }

    private func makeMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let submenu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
            return submenu
        }
        let app = menu("Knell")
        app.addItem(command("About Knell", #selector(about)))
        app.addItem(command("Check for Updates…", #selector(update)))
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(command("Hide Knell", #selector(NSApplication.hide(_:)), "h", responder: true))
        let hide = command(
            "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", responder: true)
        hide.keyEquivalentModifierMask = [.command, .option]
        app.addItem(hide)
        app.addItem(
            command("Show All", #selector(NSApplication.unhideAllApplications(_:)), responder: true))
        app.addItem(.separator())
        app.addItem(command("Quit Knell", #selector(NSApplication.terminate(_:)), "q", responder: true))
        let edit = menu("Edit")
        edit.addItem(command("Undo", Selector(("undo:")), "z", responder: true))
        edit.addItem(command("Redo", Selector(("redo:")), "Z", responder: true))
        edit.addItem(.separator())
        edit.addItem(command("Cut", #selector(NSText.cut(_:)), "x", responder: true))
        edit.addItem(command("Copy", #selector(NSText.copy(_:)), "c", responder: true))
        edit.addItem(command("Paste", #selector(NSText.paste(_:)), "v", responder: true))
        edit.addItem(command("Select All", #selector(NSText.selectAll(_:)), "a", responder: true))
        let click = menu("Click")
        actionItem.target = self
        click.addItem(actionItem)
        click.addItem(command("Test Clicks", #selector(test), "t"))
        let window = menu("Window")
        window.addItem(command("Show Knell", #selector(show), "1"))
        window.addItem(
            command("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", responder: true))
        window.addItem(command("Close", #selector(NSWindow.performClose(_:)), "w", responder: true))
        NSApp.windowsMenu = window
        let helpMenu = menu("Help")
        helpMenu.addItem(command("Knell Help", #selector(help), "?"))
        NSApp.helpMenu = helpMenu
        NSApp.mainMenu = bar
    }
}
