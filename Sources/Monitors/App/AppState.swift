import CoreGraphics
import Foundation
import Observation

enum SidebarTab: String, CaseIterable, Identifiable {
    case displays = "Displays"
    case arrangement = "Arrangement"
    case virtualScreens = "Virtual Screens"
    case streaming = "PiP & Filters"
    case ambient = "Ambient & Theme"

    var id: String { rawValue }
    var systemImage: String {
        switch self {
        case .displays: "display"
        case .arrangement: "rectangle.3.group"
        case .virtualScreens: "plus.rectangle.on.rectangle"
        case .streaming: "pip"
        case .ambient: "circle.lefthalf.filled"
        }
    }
}

@MainActor
@Observable
final class AppState {
    var selectedTab: SidebarTab? = .displays
    var settings = AppSettings()
    let displayManager = DisplayManager()
    let ambientLightService = AmbientLightService()
    let appearanceService = AppearanceService()
    let virtualDisplayService = VirtualDisplayService()
    var streamManager = StreamManager()
    var edrOverlayService = EDROverlayService()
    var colorProfileService = ColorProfileService()
    let hotkeyOSDService = HotkeyOSDService()
    var updateService = UpdateService()
    var keepAwakeService = KeepAwakeService()

    private var pollingTask: Task<Void, Never>?
    private var lastDisplayIDs: Set<CGDirectDisplayID> = []
    private var lastBuiltInBrightness: Double?

    init() {
        lastDisplayIDs = Set(displayManager.displays.map(\.id))
        SharedAppStateRef.current = self
        configureHotkeys()
        restartPollingLoop()
    }

    func syncHotkeySetting() {
        if settings.globalHotkeysEnabled && !hotkeyOSDService.hasAccessibilityPermission {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.settings.globalHotkeysEnabled, !self.hotkeyOSDService.hasAccessibilityPermission else { return }
                self.hotkeyOSDService.requestAccessibilityPermission(showFallbackAlert: true)
            }
        }
        hotkeyOSDService.setEnabled(settings.globalHotkeysEnabled)
    }

    func saveProtectedConfiguration() {
        settings.savedSnapshots = displayManager.captureSnapshots()
    }

    private func configureHotkeys() {
        hotkeyOSDService.onAdjustExternalBrightness = { [weak self] delta in
            guard let self else { return nil }
            let cursorDisplay = self.displayManager.displayUnderCursor()
            let target: DisplayInfo?
            if let cursorDisplay, !cursorDisplay.isBuiltIn {
                target = cursorDisplay
            } else {
                target = self.displayManager.displays.first(where: { !$0.isBuiltIn })
            }
            guard let target else { return nil }
            let next = max(0.05, min(1.0, target.brightness + delta))
            self.displayManager.setBrightness(next, for: target.id)
            return (target.name, next)
        }

        hotkeyOSDService.onAdjustExternalVolume = { [weak self] delta in
            guard let self else { return nil }
            let cursorDisplay = self.displayManager.displayUnderCursor()
            let target: DisplayInfo?
            if let cursorDisplay, !cursorDisplay.isBuiltIn, cursorDisplay.supportsDDC {
                target = cursorDisplay
            } else {
                target = self.displayManager.displays.first(where: { !$0.isBuiltIn && $0.supportsDDC })
            }
            guard let target else { return nil }
            let next = max(0, min(100, target.ddcVolume + delta))
            self.displayManager.setDDCVolume(next, for: target.id)
            return (target.name, Double(next) / 100.0, target.isMuted)
        }

        if settings.globalHotkeysEnabled && !hotkeyOSDService.hasAccessibilityPermission {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.settings.globalHotkeysEnabled, !self.hotkeyOSDService.hasAccessibilityPermission else { return }
                self.hotkeyOSDService.requestAccessibilityPermission(showFallbackAlert: true)
            }
        }
        hotkeyOSDService.setEnabled(settings.globalHotkeysEnabled)
    }

    func restartPollingLoop() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.settings.globalHotkeysEnabled {
                    self.hotkeyOSDService.startMediaKeyTapIfTrusted()
                }
                self.tickAmbientServices()
                self.tickBrightnessSync()
                self.checkDisplayProtection()
                for display in self.displayManager.displays {
                    self.displayManager.brightnessController.reapplyGammaIfDrifted(for: display)
                }
                let interval = max(0.5, self.settings.ambientPollingInterval)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func tickBrightnessSync() {
        guard settings.syncBrightnessWithBuiltIn,
              !settings.ambientDimmingEnabled,
              let builtIn = displayManager.displays.first(where: { $0.isBuiltIn }),
              let current = displayManager.brightnessController.getBuiltInBrightness(displayID: builtIn.id) else {
            lastBuiltInBrightness = nil
            return
        }
        guard let prev = lastBuiltInBrightness else {
            // Establish baseline without overwriting the external monitor's current brightness.
            lastBuiltInBrightness = current
            return
        }
        let delta = current - prev
        guard abs(delta) > 0.015 else { return }
        lastBuiltInBrightness = current
        for display in displayManager.displays where !display.isBuiltIn {
            let next = max(0.05, min(1.0, display.brightness + delta))
            displayManager.setBrightness(next, for: display.id)
        }
    }

    private func checkDisplayProtection() {
        cleanupOrphanedHiDPIMirrors()
        let currentIDs = Set(displayManager.displays.map(\.id))
        if currentIDs != lastDisplayIDs {
            lastDisplayIDs = currentIDs
            if settings.configProtectionEnabled {
                displayManager.restoreSnapshots(settings.savedSnapshots)
            }
        }
    }

    private func cleanupOrphanedHiDPIMirrors() {
        let mirroredVirtuals = virtualDisplayService.activeDisplays.filter { $0.mirroredToDisplayID != nil }
        guard !mirroredVirtuals.isEmpty else { return }

        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return }
        var onlineIDs = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &onlineIDs, &count) == .success else { return }
        let onlineSet = Set(onlineIDs)

        var removedAny = false
        for vDisplay in mirroredVirtuals {
            if let physicalID = vDisplay.mirroredToDisplayID, !onlineSet.contains(physicalID) {
                virtualDisplayService.removeVirtualDisplay(id: vDisplay.id)
                removedAny = true
            }
        }
        if removedAny {
            displayManager.refreshDisplays()
        }
    }

    func tickAmbientServices() {
        guard settings.ambientDimmingEnabled || settings.autoAppearanceEnabled,
              let lux = ambientLightService.sampleLux() else { return }

        if settings.ambientDimmingEnabled {
            let target = ambientLightService.targetBrightness(
                forLux: lux,
                minLux: settings.ambientMinLux,
                maxLux: settings.ambientMaxLux,
                minBrightness: settings.ambientMinBrightness,
                maxBrightness: settings.ambientMaxBrightness
            )

            for display in displayManager.displays where !display.isBuiltIn {
                if settings.excludedExternalDisplayIDs.contains(display.id) {
                    continue
                }
                if abs(display.brightness - target) > 0.015 {
                    displayManager.setBrightness(target, for: display.id)
                }
            }
        }

        if settings.autoAppearanceEnabled {
            appearanceService.evaluate(
                lux: lux,
                thresholdLux: settings.appearanceDarkThresholdLux,
                hysteresisLux: settings.appearanceHysteresisLux,
                debounceSeconds: settings.appearanceDebounceSeconds
            )
        }
    }
}
