import XCTest
@testable import MonitorsCore

final class SolarCalculatorTests: XCTestCase {
    func testSolarTimesForTaipeiWinterSolstice() throws {
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12)))

        let times = try XCTUnwrap(
            SolarCalculator.calculateSolarTimes(for: date, latitude: 25.0330, longitude: 121.5654, timeZone: tz)
        )

        let riseHour = calendar.component(.hour, from: times.sunrise)
        let setHour = calendar.component(.hour, from: times.sunset)
        XCTAssertEqual(riseHour, 6)
        XCTAssertEqual(setHour, 17)
        XCTAssertTrue(times.sunrise < times.solarNoon)
        XCTAssertTrue(times.solarNoon < times.sunset)
    }

    func testBrightnessRampsAcrossSunriseAndSunset() throws {
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        let baseDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 0)))
        let solar = SolarCalculator.customSolarTimes(for: baseDate, sunriseMinutes: 360, sunsetMinutes: 1080, timeZone: tz)

        let midnight = baseDate.addingTimeInterval(2 * 3600)
        let nightEval = SolarCalculator.evaluateBrightness(at: midnight, solarTimes: solar, minBrightness: 0.2, maxBrightness: 1.0, transitionMinutes: 60)
        XCTAssertEqual(nightEval.phase, .night)
        XCTAssertEqual(nightEval.target, 0.2, accuracy: 0.001)

        let atSunrise = solar.sunrise
        let riseEval = SolarCalculator.evaluateBrightness(at: atSunrise, solarTimes: solar, minBrightness: 0.2, maxBrightness: 1.0, transitionMinutes: 60)
        XCTAssertEqual(riseEval.phase, .sunriseTransition)
        XCTAssertEqual(riseEval.target, 0.6, accuracy: 0.01)

        let noon = baseDate.addingTimeInterval(12 * 3600)
        let dayEval = SolarCalculator.evaluateBrightness(at: noon, solarTimes: solar, minBrightness: 0.2, maxBrightness: 1.0, transitionMinutes: 60)
        XCTAssertEqual(dayEval.phase, .daytime)
        XCTAssertEqual(dayEval.target, 1.0, accuracy: 0.001)

        let atSunset = solar.sunset
        let setEval = SolarCalculator.evaluateBrightness(at: atSunset, solarTimes: solar, minBrightness: 0.2, maxBrightness: 1.0, transitionMinutes: 60)
        XCTAssertEqual(setEval.phase, .sunsetTransition)
        XCTAssertEqual(setEval.target, 0.6, accuracy: 0.01)
    }
}
