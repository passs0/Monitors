import Foundation

public struct ParsedLUT: Sendable {
    public let name: String
    public let dimension: Int
    public let cubeData: Data
}

/// Pure Swift parser for standard `.cube` 3D LUT files.
public enum LUTParser {
    public enum ParseError: LocalizedError {
        case invalidFormat
        case invalidDimension
        case incompleteData

        public var errorDescription: String? {
            switch self {
            case .invalidFormat: "Unsupported or malformed .cube LUT file."
            case .invalidDimension: "Invalid LUT_3D_SIZE value."
            case .incompleteData: "LUT file has fewer entries than declared."
            }
        }
    }

    public static func parse(url: URL) throws -> ParsedLUT {
        let content = try String(contentsOf: url, encoding: .utf8)
        var dimension = 0
        var floats: [Float] = []

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") ||
                line.hasPrefix("DOMAIN_MIN") || line.hasPrefix("DOMAIN_MAX") {
                continue
            }

            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let parsed = Int(parts[1]), parsed >= 2, parsed <= 65 {
                    dimension = parsed
                } else {
                    throw ParseError.invalidDimension
                }
                continue
            }

            let comps = line.split(whereSeparator: \.isWhitespace)
            if comps.count == 3,
               let r = Float(comps[0]),
               let g = Float(comps[1]),
               let b = Float(comps[2]) {
                floats.append(r)
                floats.append(g)
                floats.append(b)
                floats.append(1.0)
            }
        }

        guard dimension > 0 else { throw ParseError.invalidFormat }
        let expectedCount = dimension * dimension * dimension * 4
        guard floats.count >= expectedCount else { throw ParseError.incompleteData }

        let data = floats.prefix(expectedCount).withUnsafeBufferPointer { Data(buffer: $0) }
        return ParsedLUT(name: url.deletingPathExtension().lastPathComponent, dimension: dimension, cubeData: data)
    }
}
