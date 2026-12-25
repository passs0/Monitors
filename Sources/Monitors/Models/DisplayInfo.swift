import CoreGraphics
import Foundation

struct DisplayModeDescriptor: Identifiable, Hashable, @unchecked Sendable {
    let id: Int32
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let isHiDPI: Bool
    let cgMode: CGDisplayMode

    var isDefault: Bool {
        (cgMode.ioFlags & 0x4) != 0
    }

    var resolutionLabel: String {
        "\(width) × \(height)"
    }

    var detailLabel: String {
        let hz = Self.formatRefreshRate(refreshRate, isBuiltIn: false)
        return isHiDPI ? "\(width) × \(height) (HiDPI) · \(hz)" : "\(width) × \(height) · \(hz)"
    }

    static func formatRefreshRate(_ rate: Double, isBuiltIn: Bool) -> String {
        guard rate > 0 else { return "Default" }
        if isBuiltIn && rate >= 119.5 {
            return "ProMotion (120 Hz)"
        }
        let rounded = rate.rounded()
        if abs(rate - rounded) < 0.02 {
            return "\(Int(rounded)) Hz"
        }
        return String(format: "%.2f Hz", rate)
    }

    static func == (lhs: DisplayModeDescriptor, rhs: DisplayModeDescriptor) -> Bool {
        lhs.id == rhs.id && lhs.width == rhs.width && lhs.height == rhs.height && lhs.refreshRate == rhs.refreshRate
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(width)
        hasher.combine(height)
        hasher.combine(refreshRate)
    }
}

struct DisplayInfo: Identifiable, @unchecked Sendable {
    let id: CGDirectDisplayID
    let name: String
    let vendorNumber: UInt32
    let modelNumber: UInt32
    let serialNumber: UInt32
    let isBuiltIn: Bool
    let isMain: Bool
    let hasNotch: Bool
    var bounds: CGRect
    var rotation: Int
    var currentMode: DisplayModeDescriptor?
    var availableModes: [DisplayModeDescriptor]
    var supportsDDC: Bool
    var supportsDDCVolume: Bool = false
    var ddcMaxBrightness: Int = 100
    var ddcMaxVolume: Int = 100
    var brightness: Double
    var ddcVolume: Int
    var isMuted: Bool
    var usesSoftwareDimming: Bool

    var uniqueKey: String {
        "\(vendorNumber)-\(modelNumber)-\(serialNumber)-\(isBuiltIn ? "builtin" : "ext")"
    }

    var supportsNativeHiDPI: Bool {
        availableModes.contains(where: \.isHiDPI)
    }

    var isTV: Bool {
        guard !isBuiltIn else { return false }
        if let mode = currentMode, (mode.cgMode.ioFlags & 0x0010_0000) != 0 {
            return true
        }
        return Self.isTVName(name)
    }

    var symbolName: String {
        if isBuiltIn {
            return hasNotch ? "macbook.gen2" : "laptopcomputer"
        }
        return isTV ? "tv" : "display"
    }

    private static func isTVName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.contains("hdtv") || lower.contains("smarttv") {
            return true
        }
        let tokens = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return tokens.contains("tv")
            || tokens.contains("bravia")
            || tokens.contains("vizio")
            || tokens.contains("roku")
    }
}
