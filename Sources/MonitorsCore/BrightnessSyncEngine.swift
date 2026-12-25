import Foundation

/// Tracks per-display brightness offsets (deltas) relative to the active sync base target,
/// ensuring manual adjustments on external monitors are preserved even when the main display
/// or solar/ambient target changes.
public final class BrightnessSyncEngine {
    private var offsets: [String: Double] = [:]

    public init() {}

    /// Combines whichever sync sources are currently active into a single base target in `[0.05, 1.0]`.
    /// When both ambient light and sunrise–sunset are active, the dimmer of the two wins so
    /// either a dark room or nighttime dims the display.
    public static func combinedBaseTarget(
        builtInBrightness: Double?,
        ambientTarget: Double?,
        solarTarget: Double?
    ) -> Double? {
        let environmentalTarget: Double?
        switch (ambientTarget, solarTarget) {
        case let (a?, s?):
            environmentalTarget = min(a, s)
        case let (a?, nil):
            environmentalTarget = a
        case let (nil, s?):
            environmentalTarget = s
        case (nil, nil):
            environmentalTarget = nil
        }

        switch (builtInBrightness, environmentalTarget) {
        case let (b?, e?):
            // If ambient is active, it already reflects room lighting; otherwise combine built-in with solar.
            if ambientTarget != nil {
                return e
            }
            return min(b, e)
        case let (b?, nil):
            return b
        case let (nil, e?):
            return e
        case (nil, nil):
            return nil
        }
    }

    /// Records a user-initiated brightness adjustment for a display so its delta relative to
    /// `currentBaseTarget` is preserved across future sync ticks.
    public func registerManualAdjustment(
        forKey key: String,
        newBrightness: Double,
        currentBaseTarget: Double
    ) {
        offsets[key] = newBrightness - currentBaseTarget
    }

    /// Returns the offset currently stored for `key`, if any.
    public func offset(forKey key: String) -> Double? {
        offsets[key]
    }

    public func resetOffset(forKey key: String) {
        offsets.removeValue(forKey: key)
    }

    public func resetAll() {
        offsets.removeAll()
    }

    /// Computes the next brightness value for a synced display, preserving its per-display delta.
    /// Returns `nil` if the change is smaller than `minimumStep` (avoids redundant DDC writes).
    public func targetBrightness(
        forKey key: String,
        currentBrightness: Double,
        baseTarget: Double,
        minBrightness: Double = 0.05,
        maxBrightness: Double = 1.0,
        minimumStep: Double = 0.01
    ) -> Double? {
        let offset: Double
        if let existing = offsets[key] {
            offset = existing
        } else {
            // Initialize from the display's current brightness so enabling sync never causes a jump.
            offset = currentBrightness - baseTarget
            offsets[key] = offset
        }

        let desired = max(minBrightness, min(maxBrightness, baseTarget + offset))
        guard abs(desired - currentBrightness) >= minimumStep else {
            return nil
        }
        return desired
    }
}
