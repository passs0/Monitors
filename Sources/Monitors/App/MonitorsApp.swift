import AppKit
import SwiftUI

@main
struct MonitorsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                appState: appDelegate.appState,
                onOpenSettings: { appDelegate.openMainWindow() },
                onCheckUpdates: { appDelegate.checkForUpdates() },
                onQuit: { appDelegate.quitApp() }
            )
        } label: {
            Image(systemName: "display")
                .accessibilityLabel("Monitors")
        }
        .menuBarExtraStyle(.window)
        .windowResizability(.contentSize)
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
final class AppDelegate: NSObject, NSApplicationDelegate {
    let appState = AppState()
    private var mainWindow: NSWindow?

    func applicationWillTerminate(_ notification: Notification) {
        appState.keepAwakeService.stopAll()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow()
        }
        return true
    }

    func dismissMenuBarExtraWindow() {
        for win in NSApp.windows where win !== mainWindow && win.isVisible && win.className.contains("MenuBarExtra") {
            win.orderOut(nil)
        }
        if let win = NSApp.keyWindow, win !== mainWindow {
            win.orderOut(nil)
        }
    }

    func checkForUpdates() {
        dismissMenuBarExtraWindow()
        Task { await appState.updateService.checkForUpdates(presentIfUpToDate: true) }
    }

    func quitApp() {
        dismissMenuBarExtraWindow()
        NSApplication.shared.terminate(nil)
    }

    func openMainWindow() {
        dismissMenuBarExtraWindow()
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
