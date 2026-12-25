import XCTest
@testable import MonitorsCore

final class BrightnessSyncEngineTests: XCTestCase {
    func testPreservesManualDeltaDespiteMainMonitorChanges() {
        let engine = BrightnessSyncEngine()
        let key = "ext-1"

        // Main monitor at 40%, external starts at 40% -> no jump on first tick.
        XCTAssertNil(engine.targetBrightness(forKey: key, currentBrightness: 0.40, baseTarget: 0.40))

        // User tunes external monitor up to 75% while main is still at 40% (+35% delta).
        engine.registerManualAdjustment(forKey: key, newBrightness: 0.75, currentBaseTarget: 0.40)

        // Next tick with same main brightness should NOT overwrite external back to 40%.
        XCTAssertNil(engine.targetBrightness(forKey: key, currentBrightness: 0.75, baseTarget: 0.40))

        // Main monitor dims to 25% (-15%): external moves to 60% (respecting +35% delta).
        let dimmed = engine.targetBrightness(forKey: key, currentBrightness: 0.75, baseTarget: 0.25)
        XCTAssertNotNil(dimmed)
        XCTAssertEqual(dimmed ?? 0, 0.60, accuracy: 0.001)

        // Main monitor brightens to 80%: external clamps to 1.0, then when main returns to 40%,
        // external returns to 75% (delta is not lost during clamping).
        let clamped = engine.targetBrightness(forKey: key, currentBrightness: 0.60, baseTarget: 0.80)
        XCTAssertEqual(clamped ?? 0, 1.0, accuracy: 0.001)

        let restored = engine.targetBrightness(forKey: key, currentBrightness: 1.0, baseTarget: 0.40)
        XCTAssertEqual(restored ?? 0, 0.75, accuracy: 0.001)
    }

    func testCombinedBaseTargetPrefersDimmerEnvironmentalSource() {
        XCTAssertEqual(
            BrightnessSyncEngine.combinedBaseTarget(builtInBrightness: 0.8, ambientTarget: 0.5, solarTarget: 0.3),
            0.3
        )
        XCTAssertEqual(
            BrightnessSyncEngine.combinedBaseTarget(builtInBrightness: 0.4, ambientTarget: nil, solarTarget: 0.7),
            0.4
        )
        XCTAssertNil(
            BrightnessSyncEngine.combinedBaseTarget(builtInBrightness: nil, ambientTarget: nil, solarTarget: nil)
        )
    }
}
