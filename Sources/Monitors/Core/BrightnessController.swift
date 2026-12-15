import CoreGraphics
import Foundation

/// Unified brightness & software-gamma-dimming controller for built-in and external displays.
@MainActor
final class BrightnessController {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let dsHandle: UnsafeMutableRawPointer?
    private let getBrightnessFn: GetBrightnessFn?
    private let setBrightnessFn: SetBrightnessFn?
    private let ddcController: DDCController

    init(ddcController: DDCController) {
        self.ddcController = ddcController
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        self.dsHandle = handle
        if let handle {
            self.getBrightnessFn = unsafeBitCast(dlsym(handle, "DisplayServicesGetBrightness"), to: GetBrightnessFn?.self)
            self.setBrightnessFn = unsafeBitCast(dlsym(handle, "DisplayServicesSetBrightness"), to: SetBrightnessFn?.self)
        } else {
            self.getBrightnessFn = nil
            self.setBrightnessFn = nil
        }
    }

    nonisolated func getBuiltInBrightness(displayID: CGDirectDisplayID) -> Double? {
        guard let getBrightnessFn else { return nil }
        var value: Float = 0
        let status = getBrightnessFn(displayID, &value)
        return status == 0 ? Double(value) : nil
    }

    nonisolated func setBuiltInBrightness(_ value: Double, displayID: CGDirectDisplayID) {
        guard let setBrightnessFn else { return }
        let clamped = Float(max(0.0, min(1.0, value)))
        _ = setBrightnessFn(displayID, clamped)
    }

    func setBrightness(_ value: Double, for display: DisplayInfo) {
        let clamped = max(0.0, min(1.0, value))

        if display.isBuiltIn {
            setBuiltInBrightness(clamped, displayID: display.id)
            return
        }

        if display.supportsDDC && !display.usesSoftwareDimming {
            let maxDDC = max(1, display.ddcMaxBrightness)
            let ddcValue = Int((clamped * Double(maxDDC)).rounded())
            ddcController.writeVCP(displayID: display.id, code: .brightness, value: ddcValue)
            applyGammaDimming(factor: 1.0, displayID: display.id)
        } else {
            applyGammaDimming(factor: clamped, displayID: display.id)
        }
    }

    func applyGammaDimming(factor: Double, displayID: CGDirectDisplayID) {
        // Keep a safe 35% floor so software dimming never blacks out a display.
        let clamped = Float(max(0.35, min(1.0, factor)))
        let effectiveScale: Float = clamped >= 0.995 ? 1.0 : clamped

        let tableSize = 256
        var table = [CGGammaValue](repeating: 0, count: tableSize)
        for i in 0..<tableSize {
            table[i] = (Float(i) / Float(tableSize - 1)) * effectiveScale
        }

        CGSetDisplayTransferByTable(displayID, UInt32(tableSize), &table, &table, &table)
    }

    func reapplyGammaIfDrifted(for display: DisplayInfo) {
        guard !display.isBuiltIn,
              display.usesSoftwareDimming || !display.supportsDDC,
              display.brightness < 0.995 else {
            return
        }
        let target = Float(max(0.35, min(1.0, display.brightness)))
        var r = [CGGammaValue](repeating: 0, count: 256)
        var g = r
        var b = r
        var count: UInt32 = 0
        if CGGetDisplayTransferByTable(display.id, 256, &r, &g, &b, &count) == .success,
           count == 256,
           abs(r[255] - target) > 0.03 {
            applyGammaDimming(factor: display.brightness, displayID: display.id)
        }
    }
}
