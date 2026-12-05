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
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var hostingView: SizingHostingView<MenuBarView>?
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "display", accessibilityDescription: "Monitors")
            image?.isTemplate = true
            button.image = image
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        let rootView = MenuBarView(
            appState: appState,
            onDismiss: { [weak self] in self?.closeMenu() },
            onOpenSettings: { [weak self] in self?.openMainWindow() }
        )
        let hosting = SizingHostingView(rootView: rootView, fixedWidth: 330)
        hostingView = hosting

        let contentItem = NSMenuItem()
        contentItem.view = hosting
        menu.addItem(contentItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Display Settings…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updatesItem = NSMenuItem(title: "Check for Updates…", action: #selector(handleCheckForUpdates), keyEquivalent: "")
        updatesItem.target = self
        menu.addItem(updatesItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Monitors", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusMenu = menu
        item.menu = menu
        statusItem = item
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    func menuWillOpen(_ menu: NSMenu) {
        hostingView?.updateFrameSize()
    }

    func closeMenu() {
        statusMenu?.cancelTracking()
    }

    @objc private func handleOpenSettings() {
        openMainWindow()
    }

    @objc private func handleCheckForUpdates() {
        Task { await appState.updateService.checkForUpdates(presentIfUpToDate: true) }
    }

    @objc private func handleQuit() {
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

@MainActor
private final class SizingHostingView<Content: View>: NSHostingView<Content> {
    private let fixedWidth: CGFloat

    init(rootView: Content, fixedWidth: CGFloat) {
        self.fixedWidth = fixedWidth
        super.init(rootView: rootView)
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = []
        updateFrameSize()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @available(*, unavailable)
    required init(rootView: Content) {
        fatalError("init(rootView:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updateFrameSize()
    }

    func updateFrameSize() {
        let targetHeight = max(1, ceil(fittingSize.height))
        if abs(frame.size.width - fixedWidth) > 0.5 || abs(frame.size.height - targetHeight) > 0.5 {
            setFrameSize(NSSize(width: fixedWidth, height: targetHeight))
        }
    }
}
