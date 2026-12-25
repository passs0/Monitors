import Foundation
import Observation

struct ProtectedDisplaySnapshot: Codable, Equatable, Sendable {
    var width: Int
    var height: Int
    var refreshRate: Double
    var isHiDPI: Bool
    var originX: Double
    var originY: Double
}

@MainActor
@Observable
final class AppSettings {
    private enum Keys {
        static let ambientDimmingEnabled = "ambientDimmingEnabled"
        static let ambientMinBrightness = "ambientMinBrightness"
        static let ambientMaxBrightness = "ambientMaxBrightness"
        static let ambientMinLux = "ambientMinLux"
        static let ambientMaxLux = "ambientMaxLux"
        static let ambientPollingInterval = "ambientPollingInterval"
        static let autoAppearanceEnabled = "autoAppearanceEnabled"
        static let appearanceDarkThresholdLux = "appearanceDarkThresholdLux"
        static let appearanceHysteresisLux = "appearanceHysteresisLux"
        static let appearanceDebounceSeconds = "appearanceDebounceSeconds"
        static let excludedExternalDisplayIDs = "excludedExternalDisplayIDs"
        static let configProtectionEnabled = "configProtectionEnabled"
        static let globalHotkeysEnabled = "globalHotkeysEnabled"
        static let useModernHUD = "useModernHUD"
        static let syncBrightnessWithBuiltIn = "syncBrightnessWithBuiltIn"
        static let sunriseSunsetSyncEnabled = "sunriseSunsetSyncEnabled"
        static let solarUseCustomSchedule = "solarUseCustomSchedule"
        static let solarCustomSunriseMinutes = "solarCustomSunriseMinutes"
        static let solarCustomSunsetMinutes = "solarCustomSunsetMinutes"
        static let solarTransitionMinutes = "solarTransitionMinutes"
        static let solarMinBrightness = "solarMinBrightness"
        static let solarMaxBrightness = "solarMaxBrightness"
        static let solarLatitude = "solarLatitude"
        static let solarLongitude = "solarLongitude"
        static let savedSnapshots = "savedDisplaySnapshots"
        static let ambientExcludedDisplayKeys = "ambientExcludedDisplayKeys"
        static let solarExcludedDisplayKeys = "solarExcludedDisplayKeys"
        static let builtInSyncExcludedDisplayKeys = "builtInSyncExcludedDisplayKeys"
    }

    private let defaults = UserDefaults.standard

    var ambientDimmingEnabled: Bool {
        didSet { defaults.set(ambientDimmingEnabled, forKey: Keys.ambientDimmingEnabled) }
    }

    var ambientMinBrightness: Double {
        didSet { defaults.set(ambientMinBrightness, forKey: Keys.ambientMinBrightness) }
    }

    var ambientMaxBrightness: Double {
        didSet { defaults.set(ambientMaxBrightness, forKey: Keys.ambientMaxBrightness) }
    }

    var ambientMinLux: Double {
        didSet { defaults.set(ambientMinLux, forKey: Keys.ambientMinLux) }
    }

    var ambientMaxLux: Double {
        didSet { defaults.set(ambientMaxLux, forKey: Keys.ambientMaxLux) }
    }

    var ambientPollingInterval: Double {
        didSet { defaults.set(ambientPollingInterval, forKey: Keys.ambientPollingInterval) }
    }

    var autoAppearanceEnabled: Bool {
        didSet { defaults.set(autoAppearanceEnabled, forKey: Keys.autoAppearanceEnabled) }
    }

    var appearanceDarkThresholdLux: Double {
        didSet { defaults.set(appearanceDarkThresholdLux, forKey: Keys.appearanceDarkThresholdLux) }
    }

    var appearanceHysteresisLux: Double {
        didSet { defaults.set(appearanceHysteresisLux, forKey: Keys.appearanceHysteresisLux) }
    }

    var appearanceDebounceSeconds: Double {
        didSet { defaults.set(appearanceDebounceSeconds, forKey: Keys.appearanceDebounceSeconds) }
    }

    var excludedExternalDisplayIDs: Set<UInt32> {
        didSet { defaults.set(Array(excludedExternalDisplayIDs).map(Int.init), forKey: Keys.excludedExternalDisplayIDs) }
    }

    var ambientExcludedDisplayKeys: Set<String> {
        didSet { defaults.set(Array(ambientExcludedDisplayKeys), forKey: Keys.ambientExcludedDisplayKeys) }
    }

    var solarExcludedDisplayKeys: Set<String> {
        didSet { defaults.set(Array(solarExcludedDisplayKeys), forKey: Keys.solarExcludedDisplayKeys) }
    }

    var builtInSyncExcludedDisplayKeys: Set<String> {
        didSet { defaults.set(Array(builtInSyncExcludedDisplayKeys), forKey: Keys.builtInSyncExcludedDisplayKeys) }
    }

    var configProtectionEnabled: Bool {
        didSet { defaults.set(configProtectionEnabled, forKey: Keys.configProtectionEnabled) }
    }

    var globalHotkeysEnabled: Bool {
        didSet { defaults.set(globalHotkeysEnabled, forKey: Keys.globalHotkeysEnabled) }
    }

    var useModernHUD: Bool {
        didSet { defaults.set(useModernHUD, forKey: Keys.useModernHUD) }
    }

    var syncBrightnessWithBuiltIn: Bool {
        didSet { defaults.set(syncBrightnessWithBuiltIn, forKey: Keys.syncBrightnessWithBuiltIn) }
    }

    var sunriseSunsetSyncEnabled: Bool {
        didSet { defaults.set(sunriseSunsetSyncEnabled, forKey: Keys.sunriseSunsetSyncEnabled) }
    }

    var solarUseCustomSchedule: Bool {
        didSet { defaults.set(solarUseCustomSchedule, forKey: Keys.solarUseCustomSchedule) }
    }

    var solarCustomSunriseMinutes: Int {
        didSet { defaults.set(solarCustomSunriseMinutes, forKey: Keys.solarCustomSunriseMinutes) }
    }

    var solarCustomSunsetMinutes: Int {
        didSet { defaults.set(solarCustomSunsetMinutes, forKey: Keys.solarCustomSunsetMinutes) }
    }

    var solarTransitionMinutes: Double {
        didSet { defaults.set(solarTransitionMinutes, forKey: Keys.solarTransitionMinutes) }
    }

    var solarMinBrightness: Double {
        didSet { defaults.set(solarMinBrightness, forKey: Keys.solarMinBrightness) }
    }

    var solarMaxBrightness: Double {
        didSet { defaults.set(solarMaxBrightness, forKey: Keys.solarMaxBrightness) }
    }

    var solarLatitude: Double? {
        didSet {
            if let solarLatitude {
                defaults.set(solarLatitude, forKey: Keys.solarLatitude)
            } else {
                defaults.removeObject(forKey: Keys.solarLatitude)
            }
        }
    }

    var solarLongitude: Double? {
        didSet {
            if let solarLongitude {
                defaults.set(solarLongitude, forKey: Keys.solarLongitude)
            } else {
                defaults.removeObject(forKey: Keys.solarLongitude)
            }
        }
    }

    var savedSnapshots: [String: ProtectedDisplaySnapshot] {
        didSet {
            if let data = try? JSONEncoder().encode(savedSnapshots) {
                defaults.set(data, forKey: Keys.savedSnapshots)
            }
        }
    }

    init() {
        defaults.register(defaults: [
            Keys.ambientDimmingEnabled: false,
            Keys.ambientMinBrightness: 0.15,
            Keys.ambientMaxBrightness: 1.0,
            Keys.ambientMinLux: 5.0,
            Keys.ambientMaxLux: 350.0,
            Keys.ambientPollingInterval: 2.0,
            Keys.autoAppearanceEnabled: false,
            Keys.appearanceDarkThresholdLux: 35.0,
            Keys.appearanceHysteresisLux: 15.0,
            Keys.appearanceDebounceSeconds: 4.0,
            Keys.configProtectionEnabled: false,
            Keys.globalHotkeysEnabled: true,
            Keys.useModernHUD: ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26,
            Keys.syncBrightnessWithBuiltIn: false,
            Keys.sunriseSunsetSyncEnabled: false,
            Keys.solarUseCustomSchedule: false,
            Keys.solarCustomSunriseMinutes: 390,
            Keys.solarCustomSunsetMinutes: 1110,
            Keys.solarTransitionMinutes: 60.0,
            Keys.solarMinBrightness: 0.20,
            Keys.solarMaxBrightness: 1.0
        ])

        self.ambientDimmingEnabled = defaults.bool(forKey: Keys.ambientDimmingEnabled)
        self.ambientMinBrightness = defaults.double(forKey: Keys.ambientMinBrightness)
        self.ambientMaxBrightness = defaults.double(forKey: Keys.ambientMaxBrightness)
        self.ambientMinLux = defaults.double(forKey: Keys.ambientMinLux)
        self.ambientMaxLux = defaults.double(forKey: Keys.ambientMaxLux)
        self.ambientPollingInterval = defaults.double(forKey: Keys.ambientPollingInterval)
        self.autoAppearanceEnabled = defaults.bool(forKey: Keys.autoAppearanceEnabled)
        self.appearanceDarkThresholdLux = defaults.double(forKey: Keys.appearanceDarkThresholdLux)
        self.appearanceHysteresisLux = defaults.double(forKey: Keys.appearanceHysteresisLux)
        self.appearanceDebounceSeconds = defaults.double(forKey: Keys.appearanceDebounceSeconds)
        self.configProtectionEnabled = defaults.bool(forKey: Keys.configProtectionEnabled)
        self.globalHotkeysEnabled = defaults.bool(forKey: Keys.globalHotkeysEnabled)
        self.useModernHUD = defaults.bool(forKey: Keys.useModernHUD)
        self.syncBrightnessWithBuiltIn = defaults.bool(forKey: Keys.syncBrightnessWithBuiltIn)
        self.sunriseSunsetSyncEnabled = defaults.bool(forKey: Keys.sunriseSunsetSyncEnabled)
        self.solarUseCustomSchedule = defaults.bool(forKey: Keys.solarUseCustomSchedule)
        self.solarCustomSunriseMinutes = defaults.integer(forKey: Keys.solarCustomSunriseMinutes)
        self.solarCustomSunsetMinutes = defaults.integer(forKey: Keys.solarCustomSunsetMinutes)
        self.solarTransitionMinutes = defaults.double(forKey: Keys.solarTransitionMinutes)
        self.solarMinBrightness = defaults.double(forKey: Keys.solarMinBrightness)
        self.solarMaxBrightness = defaults.double(forKey: Keys.solarMaxBrightness)
        self.solarLatitude = defaults.object(forKey: Keys.solarLatitude) as? Double
        self.solarLongitude = defaults.object(forKey: Keys.solarLongitude) as? Double

        let savedIDs = defaults.array(forKey: Keys.excludedExternalDisplayIDs) as? [Int] ?? []
        self.excludedExternalDisplayIDs = Set(savedIDs.map(UInt32.init))
        self.ambientExcludedDisplayKeys = Set(defaults.stringArray(forKey: Keys.ambientExcludedDisplayKeys) ?? [])
        self.solarExcludedDisplayKeys = Set(defaults.stringArray(forKey: Keys.solarExcludedDisplayKeys) ?? [])
        self.builtInSyncExcludedDisplayKeys = Set(defaults.stringArray(forKey: Keys.builtInSyncExcludedDisplayKeys) ?? [])

        if let data = defaults.data(forKey: Keys.savedSnapshots),
           let decoded = try? JSONDecoder().decode([String: ProtectedDisplaySnapshot].self, from: data) {
            self.savedSnapshots = decoded
        } else {
            self.savedSnapshots = [:]
        }
    }
}
