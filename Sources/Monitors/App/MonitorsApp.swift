import AppKit
import SwiftUI

@main
struct MonitorsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Monitors") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Display Settings…") {
                    appDelegate.openMainWindow()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Navigate") {
                Button("Displays") { appDelegate.appState.selectedTab = .displays }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Arrangement") { appDelegate.appState.selectedTab = .arrangement }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Virtual Screens") { appDelegate.appState.selectedTab = .virtualScreens }
                    .keyboardShortcut("3", modifiers: .command)
                Button("PiP & Filters") { appDelegate.appState.selectedTab = .streaming }
                    .keyboardShortcut("4", modifiers: .command)
                Button("Ambient & Theme") { appDelegate.appState.selectedTab = .ambient }
                    .keyboardShortcut("5", modifiers: .command)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let appState = AppState()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "display", accessibilityDescription: "Monitors")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self

        let rootView = MenuBarView(
            appState: appState,
            onDismiss: { [weak self] in self?.closePopover() },
            onOpenSettings: { [weak self] in self?.openMainWindow() }
        )
        let hosting = NSHostingController(rootView: rootView)
        hosting.sizingOptions = .preferredContentSize
        pop.contentViewController = hosting
        popover = pop
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func closePopover() {
        popover?.performClose(nil)
    }

    func openMainWindow() {
        if mainWindow == nil {
            let hosting = NSHostingController(rootView: MainWindowView(appState: appState))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Monitors"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.setContentSize(NSSize(width: 780, height: 560))
            window.isReleasedWhenClosed = false
            window.center()
            mainWindow = window
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
