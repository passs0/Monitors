import Foundation

public struct SolarTimes: Sendable, Equatable {
    public let sunrise: Date
    public let sunset: Date
    public let solarNoon: Date

    public init(sunrise: Date, sunset: Date, solarNoon: Date) {
        self.sunrise = sunrise
        self.sunset = sunset
        self.solarNoon = solarNoon
    }
}

public enum SolarPhase: String, Sendable, Equatable {
    case night = "Night"
    case sunriseTransition = "Sunrise"
    case daytime = "Daytime"
    case sunsetTransition = "Sunset"
}

/// Pure Swift NOAA solar calculator for sunrise/sunset times and smooth brightness curves.
public enum SolarCalculator {
    /// Estimates a reasonable longitude in degrees from a TimeZone's GMT offset.
    public static func estimatedLongitude(for timeZone: TimeZone = .current) -> Double {
        Double(timeZone.secondsFromGMT()) / 3600.0 * 15.0
    }

    /// Computes sunrise, sunset, and solar noon for the calendar day of `date`.
    /// Returns `nil` during polar day/night where the sun does not cross the horizon.
    public static func calculateSolarTimes(
        for date: Date,
        latitude: Double,
        longitude: Double,
        timeZone: TimeZone = .current
    ) -> SolarTimes? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        guard let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) else {
            return nil
        }

        let year = calendar.component(.year, from: date)
        let isLeapYear = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
        let daysInYear = isLeapYear ? 366.0 : 365.0

        // Fractional year at solar noon (radians).
        let gamma = (2.0 * .pi / daysInYear) * Double(dayOfYear - 1)

        let eqTime = 229.18 * (
            0.000075
            + 0.001868 * cos(gamma)
            - 0.032077 * sin(gamma)
            - 0.014615 * cos(2.0 * gamma)
            - 0.040849 * sin(2.0 * gamma)
        )

        let decl = 0.006918
            - 0.399912 * cos(gamma)
            + 0.070257 * sin(gamma)
            - 0.006758 * cos(2.0 * gamma)
            + 0.000907 * sin(2.0 * gamma)
            - 0.002697 * cos(3.0 * gamma)
            + 0.001480 * sin(3.0 * gamma)

        let clampedLat = max(-89.9, min(89.9, latitude))
        let latRad = clampedLat * .pi / 180.0
        let zenithRad = 90.833 * .pi / 180.0

        let cosHourAngle = (cos(zenithRad) / (cos(latRad) * cos(decl))) - tan(latRad) * tan(decl)
        guard cosHourAngle >= -1.0 && cosHourAngle <= 1.0 else {
            return nil
        }

        let hourAngleDeg = acos(cosHourAngle) * 180.0 / .pi

        let solarNoonUTCMinutes = 720.0 - 4.0 * longitude - eqTime
        let sunriseUTCMinutes = 720.0 - 4.0 * (longitude + hourAngleDeg) - eqTime
        let sunsetUTCMinutes = 720.0 - 4.0 * (longitude - hourAngleDeg) - eqTime

        let tzOffsetMinutes = Double(timeZone.secondsFromGMT(for: date)) / 60.0
        let startOfDay = calendar.startOfDay(for: date)

        let sunrise = startOfDay.addingTimeInterval((sunriseUTCMinutes + tzOffsetMinutes) * 60.0)
        let sunset = startOfDay.addingTimeInterval((sunsetUTCMinutes + tzOffsetMinutes) * 60.0)
        let solarNoon = startOfDay.addingTimeInterval((solarNoonUTCMinutes + tzOffsetMinutes) * 60.0)

        return SolarTimes(sunrise: sunrise, sunset: sunset, solarNoon: solarNoon)
    }

    /// Builds `SolarTimes` from custom local minutes-since-midnight values.
    public static func customSolarTimes(
        for date: Date,
        sunriseMinutes: Int,
        sunsetMinutes: Int,
        timeZone: TimeZone = .current
    ) -> SolarTimes {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfDay = calendar.startOfDay(for: date)
        let clampedRise = max(0, min(1439, sunriseMinutes))
        let clampedSet = max(clampedRise + 1, min(1440, sunsetMinutes))
        let sunrise = startOfDay.addingTimeInterval(Double(clampedRise) * 60.0)
        let sunset = startOfDay.addingTimeInterval(Double(clampedSet) * 60.0)
        let solarNoon = startOfDay.addingTimeInterval(Double(clampedRise + clampedSet) * 30.0)
        return SolarTimes(sunrise: sunrise, sunset: sunset, solarNoon: solarNoon)
    }

    /// Evaluates the current solar phase and smoothstep target brightness in `[minBrightness, maxBrightness]`.
    public static func evaluateBrightness(
        at date: Date,
        solarTimes: SolarTimes,
        minBrightness: Double,
        maxBrightness: Double,
        transitionMinutes: Double = 60.0
    ) -> (target: Double, phase: SolarPhase) {
        let low = max(0.05, min(1.0, minBrightness))
        let high = max(low, min(1.0, maxBrightness))
        let halfWindow = max(60.0, transitionMinutes * 60.0)

        let riseStart = solarTimes.sunrise.addingTimeInterval(-halfWindow)
        let riseEnd = solarTimes.sunrise.addingTimeInterval(halfWindow)
        let setStart = solarTimes.sunset.addingTimeInterval(-halfWindow)
        let setEnd = solarTimes.sunset.addingTimeInterval(halfWindow)

        if date < riseStart || date >= setEnd {
            return (low, .night)
        }

        if date >= riseStart && date < riseEnd {
            let t = date.timeIntervalSince(riseStart) / (2.0 * halfWindow)
            let smooth = smoothstep(t)
            return (low + smooth * (high - low), .sunriseTransition)
        }

        if date >= riseEnd && date < setStart {
            return (high, .daytime)
        }

        // Between setStart and setEnd
        let t = date.timeIntervalSince(setStart) / (2.0 * halfWindow)
        let smooth = smoothstep(t)
        return (high - smooth * (high - low), .sunsetTransition)
    }

    private static func smoothstep(_ x: Double) -> Double {
        let t = max(0.0, min(1.0, x))
        return t * t * (3.0 - 2.0 * t)
    }
}
