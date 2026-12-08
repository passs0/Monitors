import Foundation
import Observation

/// Automatic Dark/Light mode switcher inspired by DarkModeBuddy.
/// Uses SkyLight's native appearance APIs with hysteresis and debounce to avoid flicker.
@MainActor
@Observable
final class AppearanceService {
    enum SystemAppearance: String {
        case light = "Light"
        case dark = "Dark"
    }

    private(set) var currentAppearance: SystemAppearance = .light
    private(set) var pendingTarget: SystemAppearance?

    private typealias GetAppearanceFn = @convention(c) () -> Bool
    private typealias SetAppearanceFn = @convention(c) (Bool) -> Void

    private let skyLightHandle: UnsafeMutableRawPointer?
    private let getAppearanceFn: GetAppearanceFn?
    private let setAppearanceFn: SetAppearanceFn?

    private var pendingSince: Date?
    private var lastSwitchDate: Date?
    private let minimumSwitchCooldown: TimeInterval = 30.0

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        self.skyLightHandle = handle
        if let handle {
            self.getAppearanceFn = unsafeBitCast(dlsym(handle, "SLSGetAppearanceThemeLegacy"), to: GetAppearanceFn?.self)
            self.setAppearanceFn = unsafeBitCast(dlsym(handle, "SLSSetAppearanceThemeLegacy"), to: SetAppearanceFn?.self)
        } else {
            self.getAppearanceFn = nil
            self.setAppearanceFn = nil
        }
        refreshCurrentAppearance()
    }

    func refreshCurrentAppearance() {
        guard let getAppearanceFn else { return }
        currentAppearance = getAppearanceFn() ? .dark : .light
    }

    func setAppearance(_ appearance: SystemAppearance) {
        guard let setAppearanceFn else { return }
        setAppearanceFn(appearance == .dark)
        currentAppearance = appearance
        pendingTarget = nil
        pendingSince = nil
        lastSwitchDate = Date()
    }

    func evaluate(
        lux: Double,
        thresholdLux: Double,
        hysteresisLux: Double,
        debounceSeconds: Double,
        now: Date = Date()
    ) {
        if let lastSwitchDate, now.timeIntervalSince(lastSwitchDate) < minimumSwitchCooldown {
            return
        }
        refreshCurrentAppearance()

        let halfBand = max(1.0, hysteresisLux / 2.0)
        let darkTrigger = max(0.0, thresholdLux - halfBand)
        let lightTrigger = thresholdLux + halfBand

        let desired: SystemAppearance?
        if currentAppearance == .light && lux <= darkTrigger {
            desired = .dark
        } else if currentAppearance == .dark && lux >= lightTrigger {
            desired = .light
        } else {
            desired = nil
        }

        guard let desired else {
            pendingTarget = nil
            pendingSince = nil
            return
        }

        if pendingTarget != desired {
            pendingTarget = desired
            pendingSince = now
            return
        }

        if let pendingSince, now.timeIntervalSince(pendingSince) >= debounceSeconds {
            setAppearance(desired)
        }
    }
}
