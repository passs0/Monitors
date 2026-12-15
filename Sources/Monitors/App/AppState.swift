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
    var hotkeyOSDService = HotkeyOSDService()
    var updateService = UpdateService()
    var keepAwakeService = KeepAwakeService()
    var isTogglingExternalHiDPI = false

    private var pollingTask: Task<Void, Never>?
    private var lastDisplayIDs: Set<CGDirectDisplayID> = []
    private var lastBuiltInBrightness: Double?
    private var lastAmbientTarget: Double?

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
        hotkeyOSDService.useModernHUD = settings.useModernHUD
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
            return (target.id, target.name, next)
        }

        hotkeyOSDService.onAdjustExternalVolume = { [weak self] delta in
            guard let self else { return nil }
            let cursorDisplay = self.displayManager.displayUnderCursor()
            let target: DisplayInfo?
            if let cursorDisplay, !cursorDisplay.isBuiltIn, cursorDisplay.supportsDDCVolume {
                target = cursorDisplay
            } else {
                target = self.displayManager.displays.first(where: { !$0.isBuiltIn && $0.supportsDDCVolume })
            }
            guard let target else { return nil }
            let next = max(0, min(100, target.ddcVolume + delta))
            self.displayManager.setDDCVolume(next, for: target.id)
            return (target.id, target.name, Double(next) / 100.0, target.isMuted)
        }

        if settings.globalHotkeysEnabled && !hotkeyOSDService.hasAccessibilityPermission {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.settings.globalHotkeysEnabled, !self.hotkeyOSDService.hasAccessibilityPermission else { return }
                self.hotkeyOSDService.requestAccessibilityPermission(showFallbackAlert: true)
            }
        }
        hotkeyOSDService.useModernHUD = settings.useModernHUD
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

    func activeHiDPIMirror(for displayID: CGDirectDisplayID) -> VirtualDisplayConfig? {
        virtualDisplayService.activeDisplays.first {
            $0.mirroredToDisplayID == displayID || $0.displayID == displayID
        }
    }

    func nativePixelDimensions(for display: DisplayInfo) -> (width: Int, height: Int) {
        if let maxMode = display.availableModes.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) {
            return (maxMode.pixelWidth, maxMode.pixelHeight)
        }
        if let current = display.currentMode {
            return (current.pixelWidth, current.pixelHeight)
        }
        return (1920, 1080)
    }

    @discardableResult
    func enableExternalHiDPI(
        for display: DisplayInfo,
        targetWidth: Int? = nil,
        targetHeight: Int? = nil
    ) async -> CGDirectDisplayID? {
        guard !isTogglingExternalHiDPI,
              !display.isBuiltIn,
              activeHiDPIMirror(for: display.id) == nil else { return nil }

        isTogglingExternalHiDPI = true
        defer { isTogglingExternalHiDPI = false }

        let native = nativePixelDimensions(for: display)
        let extraModes = virtualDisplayService.scaledHiDPIResolutions(
            forPhysicalWidth: native.width,
            physicalHeight: native.height
        )
        let defaultTarget = extraModes.first(where: { $0.width <= 1920 }) ?? extraModes.first ?? (native.width, native.height)
        let chosenW = targetWidth ?? defaultTarget.width
        let chosenH = targetHeight ?? defaultTarget.height
        let hz = display.currentMode?.refreshRate ?? 60.0
        let physicalMM = CGDisplayScreenSize(display.id)

        guard let virtual = virtualDisplayService.createVirtualDisplay(
            name: "\(display.name) HiDPI",
            width: chosenW,
            height: chosenH,
            refreshRate: hz >= 30.0 ? hz : 60.0,
            hiDPI: true,
            mirroredToDisplayID: display.id,
            sizeInMillimeters: physicalMM,
            extraHiDPIModes: extraModes
        ) else {
            return nil
        }

        for _ in 0..<40 {
            if CGDisplayIsOnline(virtual.displayID) != 0 { break }
            try? await Task.sleep(for: .milliseconds(50))
        }

        guard displayManager.setMirror(displayID: display.id, mirrorOf: virtual.displayID) else {
            virtualDisplayService.removeVirtualDisplay(id: virtual.id)
            displayManager.refreshDisplays()
            return nil
        }

        if let virtualDisplay = displayManager.displays.first(where: { $0.id == virtual.displayID }),
           let hiDPIMode = virtualDisplay.availableModes.first(where: {
               $0.isHiDPI && $0.width == chosenW && $0.height == chosenH
           }) ?? virtualDisplay.availableModes.first(where: { $0.isHiDPI }) {
            displayManager.applyDisplayMode(hiDPIMode, for: virtual.displayID)
        }
        return virtual.displayID
    }

    @discardableResult
    func disableExternalHiDPI(for mirror: VirtualDisplayConfig) -> CGDirectDisplayID? {
        let physicalID = mirror.mirroredToDisplayID
        if let physicalID {
            displayManager.setMirror(displayID: physicalID, mirrorOf: kCGNullDirectDisplay)
        }
        virtualDisplayService.removeVirtualDisplay(id: mirror.id)
        displayManager.refreshDisplays()
        return physicalID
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
        if !settings.ambientDimmingEnabled {
            lastAmbientTarget = nil
        }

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

            if let prev = lastAmbientTarget {
                let delta = target - prev
                if abs(delta) > 0.02 {
                    lastAmbientTarget = target
                    for display in displayManager.displays where !display.isBuiltIn {
                        if settings.excludedExternalDisplayIDs.contains(display.id) {
                            continue
                        }
                        let next = max(0.05, min(1.0, display.brightness + delta))
                        displayManager.setBrightness(next, for: display.id)
                    }
                }
            } else {
                // Establish baseline on first sample so manual brightness adjustments are never overwritten.
                lastAmbientTarget = target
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
