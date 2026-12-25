import AppIntents
import Foundation

@MainActor
enum SharedAppStateRef {
    static weak var current: AppState?
}

struct SetExternalBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Set External Display Brightness"
    static let description = IntentDescription("Sets brightness (0–100%) on connected external displays.")

    @Parameter(title: "Brightness (%)", default: 75, inclusiveRange: (5, 100))
    var percentage: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let state = SharedAppStateRef.current else {
            return .result(dialog: "Open Monitors to adjust displays.")
        }
        let target = Double(max(5, min(100, percentage))) / 100.0
        let externals = state.displayManager.displays.filter { !$0.isBuiltIn }
        for display in externals {
            state.displayManager.setBrightness(target, for: display.id)
        }
        return .result(dialog: "Set external display brightness to \(percentage)%.")
    }
}

struct ToggleAmbientDimmingIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Ambient External Dimming"
    static let description = IntentDescription("Turns automatic ambient light dimming for external monitors on or off.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let state = SharedAppStateRef.current else {
            return .result(dialog: "Open Monitors to toggle ambient dimming.")
        }
        state.settings.ambientDimmingEnabled.toggle()
        let status = state.settings.ambientDimmingEnabled ? "enabled" : "disabled"
        return .result(dialog: "Ambient external dimming \(status).")
    }
}

struct ToggleSunriseSunsetSyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Sunrise–Sunset Sync"
    static let description = IntentDescription("Turns sunrise–sunset brightness sync for external monitors on or off.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let state = SharedAppStateRef.current else {
            return .result(dialog: "Open Monitors to toggle sunrise–sunset sync.")
        }
        state.settings.sunriseSunsetSyncEnabled.toggle()
        let status = state.settings.sunriseSunsetSyncEnabled ? "enabled" : "disabled"
        return .result(dialog: "Sunrise–sunset sync \(status).")
    }
}

struct ToggleAutoAppearanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Auto Dark/Light Mode"
    static let description = IntentDescription("Turns ambient-light-based Dark/Light Mode switching on or off.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let state = SharedAppStateRef.current else {
            return .result(dialog: "Open Monitors to toggle auto appearance.")
        }
        state.settings.autoAppearanceEnabled.toggle()
        let status = state.settings.autoAppearanceEnabled ? "enabled" : "disabled"
        return .result(dialog: "Automatic Dark/Light mode \(status).")
    }
}

struct CreateVirtualDisplayIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Virtual Display"
    static let description = IntentDescription("Creates a HiDPI virtual display with the given resolution.")

    @Parameter(title: "Width", default: 1920)
    var width: Int

    @Parameter(title: "Height", default: 1080)
    var height: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let state = SharedAppStateRef.current else {
            return .result(dialog: "Open Monitors to create a virtual display.")
        }
        if let created = state.virtualDisplayService.createVirtualDisplay(
            name: "Virtual Display",
            width: max(640, width),
            height: max(480, height),
            hiDPI: true
        ) {
            state.displayManager.refreshDisplays()
            return .result(dialog: "Created \(created.width)×\(created.height) HiDPI virtual display.")
        }
        return .result(dialog: "Unable to create virtual display.")
    }
}

struct ToggleKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Keep Display Awake"
    static let description = IntentDescription("Turns display sleep prevention on or off.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let state = SharedAppStateRef.current else {
            return .result(dialog: "Open Monitors to toggle Keep Display Awake.")
        }
        state.keepAwakeService.isEnabled.toggle()
        let status = state.keepAwakeService.isEnabled ? "enabled" : "disabled"
        return .result(dialog: "Keep Display Awake \(status).")
    }
}

struct MonitorsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SetExternalBrightnessIntent(),
            phrases: ["Set external display brightness in \(.applicationName)"],
            shortTitle: "Set External Brightness",
            systemImageName: "sun.max.fill"
        )
        AppShortcut(
            intent: ToggleAmbientDimmingIntent(),
            phrases: ["Toggle ambient dimming in \(.applicationName)"],
            shortTitle: "Toggle Ambient Dimming",
            systemImageName: "sun.min.fill"
        )
        AppShortcut(
            intent: ToggleSunriseSunsetSyncIntent(),
            phrases: ["Toggle sunrise sunset sync in \(.applicationName)"],
            shortTitle: "Toggle Sunrise–Sunset Sync",
            systemImageName: "sun.horizon.fill"
        )
        AppShortcut(
            intent: ToggleAutoAppearanceIntent(),
            phrases: ["Toggle auto appearance in \(.applicationName)"],
            shortTitle: "Toggle Auto Theme",
            systemImageName: "circle.lefthalf.filled"
        )
        AppShortcut(
            intent: CreateVirtualDisplayIntent(),
            phrases: ["Create a virtual display in \(.applicationName)"],
            shortTitle: "Create Virtual Display",
            systemImageName: "plus.rectangle.on.rectangle"
        )
        AppShortcut(
            intent: ToggleKeepAwakeIntent(),
            phrases: ["Toggle keep display awake in \(.applicationName)"],
            shortTitle: "Keep Display Awake",
            systemImageName: "cup.and.saucer"
        )
    }
}
