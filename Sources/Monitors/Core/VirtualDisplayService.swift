import CoreGraphics
import Foundation
import ObjectiveC
import Observation

struct VirtualDisplayConfig: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var width: Int
    var height: Int
    var refreshRate: Double
    var hiDPI: Bool
    var displayID: CGDirectDisplayID
    var mirroredToDisplayID: CGDirectDisplayID?

    static let presets: [(label: String, width: Int, height: Int, hiDPI: Bool)] = [
        ("1920 × 1080 (FHD HiDPI)", 1920, 1080, true),
        ("2560 × 1440 (QHD HiDPI)", 2560, 1440, true),
        ("3840 × 2160 (4K HiDPI)", 3840, 2160, true),
        ("1600 × 900 (Scaled HiDPI)", 1600, 900, true),
        ("3440 × 1440 (Ultrawide)", 3440, 1440, false)
    ]
}

/// Creates and manages virtual displays using CoreGraphics's CGVirtualDisplay runtime classes.
@MainActor
@Observable
final class VirtualDisplayService {
    private(set) var activeDisplays: [VirtualDisplayConfig] = []
    private var retainedInstances: [UUID: NSObject] = [:]

    var isSupported: Bool {
        NSClassFromString("CGVirtualDisplay") != nil &&
        NSClassFromString("CGVirtualDisplayDescriptor") != nil &&
        NSClassFromString("CGVirtualDisplaySettings") != nil &&
        NSClassFromString("CGVirtualDisplayMode") != nil
    }

    func scaledHiDPIResolutions(forPhysicalWidth physicalW: Int, physicalHeight physicalH: Int) -> [(width: Int, height: Int)] {
        guard physicalW > 0, physicalH > 0 else { return [] }
        let aspect = Double(physicalH) / Double(physicalW)
        // macOS CGVirtualDisplay drops >1920 HiDPI modes if maxPixelsWide reaches 7680 (8K);
        // cap logical width at 3360 (6720 px) for 4K+ panels, while allowing full 100% HiDPI on 1080p/1440p.
        let maxLogicalW = physicalW >= 3840
            ? min(Int((Double(physicalW) * 0.875).rounded()), 3360)
            : physicalW

        var widths: [Int] = [physicalW]
        for pct in stride(from: 85, through: 35, by: -5) {
            widths.append(Int((Double(physicalW) * Double(pct) / 100.0).rounded()))
        }
        widths.append(Int((Double(physicalW) * 0.875).rounded()))
        widths.append(Int((Double(physicalW) * (2.0 / 3.0)).rounded()))
        widths.append(Int((Double(physicalW) * 0.5625).rounded()))
        widths.append(contentsOf: [2560, 2304, 2048, 1920, 1680, 1600, 1440, 1280])

        var seen = Set<Int>()
        var results: [(width: Int, height: Int)] = []
        for rawW in widths {
            let w = rawW & ~1
            guard w >= 960, w <= maxLogicalW, seen.insert(w).inserted else { continue }
            let h = max(2, Int((Double(w) * aspect).rounded()) & ~1)
            results.append((w, h))
        }
        return results.sorted { $0.width > $1.width }
    }

    @discardableResult
    func createVirtualDisplay(
        name: String,
        width: Int,
        height: Int,
        refreshRate: Double = 60.0,
        hiDPI: Bool = true,
        mirroredToDisplayID: CGDirectDisplayID? = nil,
        sizeInMillimeters: CGSize? = nil,
        extraHiDPIModes: [(width: Int, height: Int)] = []
    ) -> VirtualDisplayConfig? {
        guard let descCls = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settingsCls = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let modeCls = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type,
              let displayCls = NSClassFromString("CGVirtualDisplay") as? NSObject.Type else {
            return nil
        }

        let maxLogicalW = hiDPI ? max(width, extraHiDPIModes.map(\.width).max() ?? width) : width
        let maxLogicalH = hiDPI ? max(height, extraHiDPIModes.map(\.height).max() ?? height) : height
        let pixelWidth: Int
        let pixelHeight: Int
        if hiDPI {
            pixelWidth = min(maxLogicalW * 2, 7680) & ~1
            let aspect = Double(maxLogicalH) / Double(max(1, maxLogicalW))
            pixelHeight = max(2, Int((Double(pixelWidth) * aspect).rounded()) & ~1)
        } else {
            pixelWidth = width
            pixelHeight = height
        }

        let physicalMM: NSSize
        if let sizeInMillimeters, sizeInMillimeters.width > 0, sizeInMillimeters.height > 0 {
            physicalMM = NSSize(width: sizeInMillimeters.width, height: sizeInMillimeters.height)
        } else {
            let aspect = Double(height) / Double(max(1, width))
            physicalMM = NSSize(width: 597, height: (597.0 * aspect).rounded())
        }

        let descriptor = descCls.init()
        descriptor.setValue(name, forKey: "name")
        descriptor.setValue(UInt32(pixelWidth), forKey: "maxPixelsWide")
        descriptor.setValue(UInt32(pixelHeight), forKey: "maxPixelsHigh")
        descriptor.setValue(physicalMM, forKey: "sizeInMillimeters")
        descriptor.setValue(UInt32(0x1234), forKey: "vendorID")
        descriptor.setValue(UInt32(0x5678), forKey: "productID")
        descriptor.setValue(UInt32.random(in: 1000...99999), forKey: "serialNum")
        descriptor.setValue(DispatchQueue.main, forKey: "queue")

        let modeInitSel = NSSelectorFromString("initWithWidth:height:refreshRate:")
        guard let modeImp = class_getMethodImplementation(modeCls, modeInitSel) else {
            return nil
        }
        typealias ModeInitFn = @Sendable @convention(c) (AnyObject, Selector, UInt, UInt, Double) -> AnyObject?
        let initMode = unsafeBitCast(modeImp, to: ModeInitFn.self)

        var modes: [AnyObject] = []
        let effectiveHz = refreshRate >= 30.0 ? refreshRate : 60.0
        var addedSizes = Set<String>()

        func appendMode(w: Int, h: Int, hz: Double) {
            let key = "\(w)x\(h)@\(Int(hz.rounded()))"
            guard addedSizes.insert(key).inserted,
                  let instance = class_createInstance(modeCls, 0) as? NSObject,
                  let mode = initMode(instance, modeInitSel, UInt(w), UInt(h), hz) else { return }
            modes.append(mode)
        }

        if hiDPI {
            for candidate in [(width, height)] + extraHiDPIModes {
                guard candidate.width * 2 <= pixelWidth, candidate.height * 2 <= pixelHeight else { continue }
                appendMode(w: candidate.width, h: candidate.height, hz: effectiveHz)
                if abs(effectiveHz - 60.0) > 0.5 {
                    appendMode(w: candidate.width, h: candidate.height, hz: 60.0)
                }
            }
        }
        appendMode(w: pixelWidth, h: pixelHeight, hz: effectiveHz)
        if abs(effectiveHz - 60.0) > 0.5 {
            appendMode(w: pixelWidth, h: pixelHeight, hz: 60.0)
        }
        guard !modes.isEmpty else { return nil }

        let settings = settingsCls.init()
        settings.setValue(hiDPI ? 1 : 0, forKey: "hiDPI")
        settings.setValue(modes, forKey: "modes")

        let displayInitSel = NSSelectorFromString("initWithDescriptor:")
        guard let displayAlloc = class_createInstance(displayCls, 0) as? NSObject,
              let displayImp = class_getMethodImplementation(displayCls, displayInitSel) else {
            return nil
        }
        typealias DisplayInitFn = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?
        let initDisplay = unsafeBitCast(displayImp, to: DisplayInitFn.self)
        guard let virtualDisplay = initDisplay(displayAlloc, displayInitSel, descriptor) as? NSObject else {
            return nil
        }

        let applySel = NSSelectorFromString("applySettings:")
        guard let applyImp = class_getMethodImplementation(displayCls, applySel) else {
            return nil
        }
        typealias ApplyFn = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        let applySettings = unsafeBitCast(applyImp, to: ApplyFn.self)
        guard applySettings(virtualDisplay, applySel, settings) else {
            return nil
        }

        let rawID = (virtualDisplay.value(forKey: "displayID") as? NSNumber)?.uint32Value ?? 0
        guard rawID != 0 else { return nil }

        let id = UUID()
        let config = VirtualDisplayConfig(
            id: id,
            name: name,
            width: width,
            height: height,
            refreshRate: refreshRate,
            hiDPI: hiDPI,
            displayID: CGDirectDisplayID(rawID),
            mirroredToDisplayID: mirroredToDisplayID
        )
        retainedInstances[id] = virtualDisplay
        activeDisplays.append(config)
        return config
    }

    func removeVirtualDisplay(id: UUID) {
        retainedInstances.removeValue(forKey: id)
        activeDisplays.removeAll { $0.id == id }
    }
}
