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
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let appState = AppState()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var menuHostingView: MenuHostingView<MenuBarView>?
    private var footerItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.keepAwakeService.stopAll(synchronous: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "display", accessibilityDescription: "Monitors")
            image?.isTemplate = true
            button.image = image
        }

        statusMenu.delegate = self
        statusMenu.autoenablesItems = false

        let rootView = MenuBarView(
            appState: appState,
            onSubmenuChanged: { [weak self] isSubmenuActive in
                self?.setFooterHidden(isSubmenuActive)
            }
        )
        let hosting = MenuHostingView(rootView: rootView)
        hosting.fixedWidth = 330
        menuHostingView = hosting

        let contentItem = NSMenuItem()
        contentItem.view = hosting
        statusMenu.addItem(contentItem)

        let topSeparator = NSMenuItem.separator()
        let settingsItem = NSMenuItem(
            title: "Display Settings…",
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)

        let updatesItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(handleCheckUpdates),
            keyEquivalent: ""
        )
        updatesItem.target = self
        updatesItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)

        let bottomSeparator = NSMenuItem.separator()
        let quitItem = NSMenuItem(
            title: "Quit Monitors",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)

        footerItems = [topSeparator, settingsItem, updatesItem, bottomSeparator, quitItem]
        for item in footerItems {
            statusMenu.addItem(item)
        }

        statusItem.menu = statusMenu
    }

    private func setFooterHidden(_ hidden: Bool) {
        for item in footerItems {
            item.isHidden = hidden
        }
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        setFooterHidden(false)
        NotificationCenter.default.post(name: .monitorsMenuWillOpen, object: nil)
        menuHostingView?.updateFittingSize()
    }

    func menuDidClose(_ menu: NSMenu) {
        NotificationCenter.default.post(name: .monitorsMenuDidClose, object: nil)
        setFooterHidden(false)
    }

    // MARK: - Actions

    @objc private func handleOpenSettings() {
        openMainWindow()
    }

    @objc private func handleCheckUpdates() {
        checkForUpdates()
    }

    @objc private func handleQuit() {
        quitApp()
    }

    func checkForUpdates() {
        Task { await appState.updateService.checkForUpdates(presentIfUpToDate: true) }
    }

    func quitApp() {
        NSApplication.shared.terminate(nil)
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

extension Notification.Name {
    static let monitorsMenuWillOpen = Notification.Name("monitorsMenuWillOpen")
    static let monitorsMenuDidClose = Notification.Name("monitorsMenuDidClose")
}

private final class MenuHostingView<Content: View>: NSHostingView<Content> {
    var fixedWidth: CGFloat = 330

    override func layout() {
        super.layout()
        updateFittingSize()
    }

    func updateFittingSize() {
        let fitting = fittingSize
        let targetSize = NSSize(width: fixedWidth, height: ceil(fitting.height))
        if abs(frame.size.width - targetSize.width) > 0.5 || abs(frame.size.height - targetSize.height) > 0.5 {
            setFrameSize(targetSize)
        }
    }
}
