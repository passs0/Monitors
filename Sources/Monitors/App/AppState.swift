import CoreGraphics
import Foundation
import MonitorsCore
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
    let locationService = LocationService()
    let virtualDisplayService = VirtualDisplayService()
    var streamManager = StreamManager()
    var edrOverlayService = EDROverlayService()
    var colorProfileService = ColorProfileService()
    var hotkeyOSDService = HotkeyOSDService()
    var updateService = UpdateService()
    var keepAwakeService = KeepAwakeService()
    var isTogglingExternalHiDPI = false
    var lastHiDPIError: String?

    private var pollingTask: Task<Void, Never>?
    private var lastDisplayIDs: Set<CGDirectDisplayID> = []
    private let brightnessSyncEngine = BrightnessSyncEngine()
    private var lastSyncBaseTarget: Double?

    init() {
        lastDisplayIDs = Set(displayManager.displays.map(\.id))
        SharedAppStateRef.current = self
        configureSyncCallbacks()
        configureHotkeys()
        if settings.sunriseSunsetSyncEnabled && !settings.solarUseCustomSchedule {
            locationService.requestLocationIfNeeded()
        }
        restartPollingLoop()
    }

    private func configureSyncCallbacks() {
        locationService.onLocationUpdated = { [weak self] lat, lon in
            guard let self else { return }
            self.settings.solarLatitude = lat
            self.settings.solarLongitude = lon
        }

        displayManager.onUserBrightnessChanged = { [weak self] display, newBrightness in
            guard let self, let baseTarget = self.lastSyncBaseTarget else { return }
            self.brightnessSyncEngine.registerManualAdjustment(
                forKey: display.uniqueKey,
                newBrightness: newBrightness,
                currentBaseTarget: baseTarget
            )
        }

        displayManager.onDDCProbed = { [weak self] display in
            self?.brightnessSyncEngine.resetOffset(forKey: display.uniqueKey)
        }
    }

    func currentSolarStatus(at date: Date = Date()) -> (times: SolarTimes, phase: SolarPhase, target: Double) {
        let times: SolarTimes
        if settings.solarUseCustomSchedule {
            times = SolarCalculator.customSolarTimes(
                for: date,
                sunriseMinutes: settings.solarCustomSunriseMinutes,
                sunsetMinutes: settings.solarCustomSunsetMinutes
            )
        } else {
            let lat = settings.solarLatitude ?? 37.7749
            let lon = settings.solarLongitude ?? SolarCalculator.estimatedLongitude()
            times = SolarCalculator.calculateSolarTimes(for: date, latitude: lat, longitude: lon)
                ?? SolarCalculator.customSolarTimes(
                    for: date,
                    sunriseMinutes: settings.solarCustomSunriseMinutes,
                    sunsetMinutes: settings.solarCustomSunsetMinutes
                )
        }
        let evaluation = SolarCalculator.evaluateBrightness(
            at: date,
            solarTimes: times,
            minBrightness: settings.solarMinBrightness,
            maxBrightness: settings.solarMaxBrightness,
            transitionMinutes: settings.solarTransitionMinutes
        )
        return (times, evaluation.phase, evaluation.target)
    }

    func externalBrightnessDelta(for display: DisplayInfo) -> Double? {
        brightnessSyncEngine.offset(forKey: display.uniqueKey)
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
                self.checkDisplayProtection()
                for display in self.displayManager.displays {
                    self.displayManager.brightnessController.reapplyGammaIfDrifted(for: display)
                }
                let interval = max(0.5, self.settings.ambientPollingInterval)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func tickAmbientServices() {
        let needsALS = settings.ambientDimmingEnabled || settings.autoAppearanceEnabled
        let lux = needsALS ? ambientLightService.sampleLux() : nil

        let builtInTarget: Double?
        if settings.syncBrightnessWithBuiltIn,
           let builtIn = displayManager.displays.first(where: { $0.isBuiltIn }),
           let current = displayManager.brightnessController.getBuiltInBrightness(displayID: builtIn.id) {
            builtInTarget = current
        } else {
            builtInTarget = nil
        }

        let ambientTarget: Double?
        if settings.ambientDimmingEnabled, let lux {
            ambientTarget = ambientLightService.targetBrightness(
                forLux: lux,
                minLux: settings.ambientMinLux,
                maxLux: settings.ambientMaxLux,
                minBrightness: settings.ambientMinBrightness,
                maxBrightness: settings.ambientMaxBrightness
            )
        } else {
            ambientTarget = nil
        }

        let solarTarget: Double? = settings.sunriseSunsetSyncEnabled ? currentSolarStatus().target : nil

        var anySyncApplied = false
        for display in displayManager.displays where !display.isBuiltIn {
            if settings.excludedExternalDisplayIDs.contains(display.id) {
                continue
            }
            let key = displaySettingsKey(for: display)
            let dBuiltIn = settings.builtInSyncExcludedDisplayKeys.contains(key) ? nil : builtInTarget
            let dAmbient = settings.ambientExcludedDisplayKeys.contains(key) ? nil : ambientTarget
            let dSolar = settings.solarExcludedDisplayKeys.contains(key) ? nil : solarTarget

            guard let baseTarget = BrightnessSyncEngine.combinedBaseTarget(
                builtInBrightness: dBuiltIn,
                ambientTarget: dAmbient,
                solarTarget: dSolar
            ) else { continue }

            anySyncApplied = true
            lastSyncBaseTarget = baseTarget
            if let next = brightnessSyncEngine.targetBrightness(
                forKey: display.uniqueKey,
                currentBrightness: display.brightness,
                baseTarget: baseTarget
            ) {
                displayManager.setBrightness(next, for: display.id, isSyncAdjustment: true)
            }
        }
        if !anySyncApplied {
            lastSyncBaseTarget = nil
            brightnessSyncEngine.resetAll()
        }

        if settings.autoAppearanceEnabled, let lux {
            appearanceService.evaluate(
                lux: lux,
                thresholdLux: settings.appearanceDarkThresholdLux,
                hysteresisLux: settings.appearanceHysteresisLux,
                debounceSeconds: settings.appearanceDebounceSeconds
            )
        }
    }

    func displaySettingsKey(for display: DisplayInfo) -> String {
        if let mirror = activeHiDPIMirror(for: display.id),
           let physicalID = mirror.mirroredToDisplayID,
           let physical = displayManager.disconnectedDisplays.first(where: { $0.id == physicalID })
            ?? displayManager.displays.first(where: { $0.id == physicalID }) {
            return physical.uniqueKey
        }
        return display.uniqueKey
    }

    func isAmbientDimmingEnabled(for display: DisplayInfo) -> Bool {
        settings.ambientDimmingEnabled && !settings.ambientExcludedDisplayKeys.contains(displaySettingsKey(for: display))
    }

    func setAmbientDimming(_ enabled: Bool, for display: DisplayInfo) {
        let key = displaySettingsKey(for: display)
        if enabled {
            if !settings.ambientDimmingEnabled {
                for other in displayManager.displays where !other.isBuiltIn && displaySettingsKey(for: other) != key {
                    settings.ambientExcludedDisplayKeys.insert(displaySettingsKey(for: other))
                }
                settings.ambientDimmingEnabled = true
            }
            settings.ambientExcludedDisplayKeys.remove(key)
        } else {
            settings.ambientExcludedDisplayKeys.insert(key)
        }
    }

    func isSunriseSunsetEnabled(for display: DisplayInfo) -> Bool {
        settings.sunriseSunsetSyncEnabled && !settings.solarExcludedDisplayKeys.contains(displaySettingsKey(for: display))
    }

    func setSunriseSunset(_ enabled: Bool, for display: DisplayInfo) {
        let key = displaySettingsKey(for: display)
        if enabled {
            if !settings.sunriseSunsetSyncEnabled {
                for other in displayManager.displays where !other.isBuiltIn && displaySettingsKey(for: other) != key {
                    settings.solarExcludedDisplayKeys.insert(displaySettingsKey(for: other))
                }
                settings.sunriseSunsetSyncEnabled = true
            }
            settings.solarExcludedDisplayKeys.remove(key)
            if !settings.solarUseCustomSchedule {
                locationService.requestLocationIfNeeded()
            }
        } else {
            settings.solarExcludedDisplayKeys.insert(key)
        }
    }

    func isBuiltInSyncEnabled(for display: DisplayInfo) -> Bool {
        settings.syncBrightnessWithBuiltIn && !settings.builtInSyncExcludedDisplayKeys.contains(displaySettingsKey(for: display))
    }

    func setBuiltInSync(_ enabled: Bool, for display: DisplayInfo) {
        let key = displaySettingsKey(for: display)
        if enabled {
            if !settings.syncBrightnessWithBuiltIn {
                for other in displayManager.displays where !other.isBuiltIn && displaySettingsKey(for: other) != key {
                    settings.builtInSyncExcludedDisplayKeys.insert(displaySettingsKey(for: other))
                }
                settings.syncBrightnessWithBuiltIn = true
            }
            settings.builtInSyncExcludedDisplayKeys.remove(key)
        } else {
            settings.builtInSyncExcludedDisplayKeys.insert(key)
        }
    }

    func activeHiDPIMirror(for displayID: CGDirectDisplayID) -> VirtualDisplayConfig? {
        virtualDisplayService.activeDisplays.first {
            $0.mirroredToDisplayID == displayID || $0.displayID == displayID
        }
    }

    func canEnableExternalHiDPI(for display: DisplayInfo) -> Bool {
        !display.isBuiltIn &&
        activeHiDPIMirror(for: display.id) == nil &&
        !virtualDisplayService.activeDisplays.contains(where: { $0.displayID == display.id })
    }

    func nativePixelDimensions(for display: DisplayInfo) -> (width: Int, height: Int) {
        if let refMode = display.currentMode ?? display.availableModes.first(where: \.isDefault) {
            let refAspect = Double(refMode.width) / Double(max(1, refMode.height))
            if let maxSameAspect = display.availableModes
                .filter({ abs((Double($0.width) / Double(max(1, $0.height))) - refAspect) < 0.05 })
                .max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) {
                return (maxSameAspect.pixelWidth, maxSameAspect.pixelHeight)
            }
            return (refMode.pixelWidth, refMode.pixelHeight)
        }
        if let maxMode = display.availableModes.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) {
            return (maxMode.pixelWidth, maxMode.pixelHeight)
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
              canEnableExternalHiDPI(for: display) else {
            NSLog("[Monitors] enableExternalHiDPI guard blocked: toggling=%d canEnable=%d", isTogglingExternalHiDPI ? 1 : 0, canEnableExternalHiDPI(for: display) ? 1 : 0)
            return nil
        }

        lastHiDPIError = nil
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

        guard let virtual = virtualDisplayService.createVirtualDisplay(
            name: "\(display.name) HiDPI",
            width: chosenW,
            height: chosenH,
            refreshRate: hz >= 30.0 ? hz : 60.0,
            hiDPI: true,
            mirroredToDisplayID: display.id,
            sizeInMillimeters: nil,
            extraHiDPIModes: extraModes
        ) else {
            lastHiDPIError = "Failed to create HiDPI virtual display."
            NSLog("[Monitors] createVirtualDisplay returned nil for display %u (%dx%d)", display.id, chosenW, chosenH)
            return nil
        }

        var mirrored = displayManager.setMirror(displayID: display.id, mirrorOf: virtual.displayID)
        if !mirrored && displayManager.lastMirrorErrorCode == 1001 {
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(20))
                if displayManager.setMirror(displayID: display.id, mirrorOf: virtual.displayID) {
                    mirrored = true
                    break
                }
                if displayManager.lastMirrorErrorCode != 1001 { break }
            }
        }
        guard mirrored else {
            let code = displayManager.lastMirrorErrorCode.map { " (CGError \($0))" } ?? ""
            lastHiDPIError = "macOS could not mirror this display to the HiDPI virtual screen\(code)."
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
        virtualDisplayService.removeVirtualDisplay(id: mirror.id)
        if let physicalID, CGDisplayIsInMirrorSet(physicalID) != 0 {
            displayManager.setMirror(displayID: physicalID, mirrorOf: kCGNullDirectDisplay)
        }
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
}
