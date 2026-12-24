import XCTest
@testable import MonitorsCore

final class LUTParserTests: XCTestCase {
    func testParsesValid2x2x2CubeLUT() throws {
        let cube = """
        TITLE "Identity 2x2x2"
        LUT_3D_SIZE 2
        0.0 0.0 0.0
        1.0 0.0 0.0
        0.0 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.0 1.0
        0.0 1.0 1.0
        1.0 1.0 1.0
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-\(UUID().uuidString).cube")
        try cube.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let parsed = try LUTParser.parse(url: url)
        XCTAssertEqual(parsed.dimension, 2)
        XCTAssertEqual(parsed.cubeData.count, 2 * 2 * 2 * 4 * MemoryLayout<Float>.size)
    }

    func testRejectsMissingSizeHeader() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).cube")
        try "0.0 0.0 0.0\n".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try LUTParser.parse(url: url))
    }
}
