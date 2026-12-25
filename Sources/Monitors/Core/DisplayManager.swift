import AppKit
import CoreGraphics
import Foundation
import IOKit
import Observation

@MainActor
@Observable
final class DisplayManager {
    private(set) var displays: [DisplayInfo] = []
    private(set) var disconnectedDisplays: [DisplayInfo] = []

    let ddcController = DDCController()
    let brightnessController: BrightnessController
    var onUserBrightnessChanged: ((DisplayInfo, Double) -> Void)?
    var onDDCProbed: ((DisplayInfo) -> Void)?

    private typealias SetRotationFn = @convention(c) (CGDirectDisplayID, Int32) -> Int32
    private typealias ConfigureEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> Int32
    private typealias GetDisplayListFn = @convention(c) (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?) -> Int32
    private let skyLightHandle: UnsafeMutableRawPointer?
    private let setRotationFn: SetRotationFn?
    private let configureEnabledFn: ConfigureEnabledFn?
    private let getDisplayListFn: GetDisplayListFn?

    @ObservationIgnored nonisolated(unsafe) private var callbackRegistered = false
    @ObservationIgnored nonisolated(unsafe) private var screenParamsObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var refreshWorkItem: DispatchWorkItem?
    @ObservationIgnored private var togglingDisplayIDs: Set<CGDirectDisplayID> = []

    init() {
        let slHandle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
        self.skyLightHandle = slHandle
        self.setRotationFn = slHandle.flatMap { unsafeBitCast(dlsym($0, "SLSSetDisplayRotation"), to: SetRotationFn?.self) }
        self.configureEnabledFn = slHandle.flatMap { unsafeBitCast(dlsym($0, "SLSConfigureDisplayEnabled"), to: ConfigureEnabledFn?.self) }
        self.getDisplayListFn = slHandle.flatMap { unsafeBitCast(dlsym($0, "SLSGetDisplayList"), to: GetDisplayListFn?.self) }
        self.brightnessController = BrightnessController(ddcController: ddcController)
        refreshDisplays()
        registerReconfigurationCallback()
    }

    deinit {
        refreshWorkItem?.cancel()
        if let screenParamsObserver {
            NotificationCenter.default.removeObserver(screenParamsObserver)
        }
        if callbackRegistered {
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigurationCallback, selfPtr)
        }
    }

    func refreshDisplays() {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            displays = []
            return
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            return
        }

        let externalIDs = displayIDs.filter { CGDisplayIsBuiltin($0) == 0 }

        let screenByID = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, NSScreen)? in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return nil
                }
                return (CGDirectDisplayID(number.uint32Value), screen)
            }
        )

        var updated: [DisplayInfo] = []
        for id in displayIDs {
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let isMain = CGDisplayIsMain(id) != 0
            let screen = screenByID[id]
            let name = screen?.localizedName ?? (isBuiltIn ? "Built-in Display" : "External Display \(id)")
            let bounds = CGDisplayBounds(id)
            let rotation = Int(CGDisplayRotation(id))
            let modes = availableModes(for: id)
            let current = currentModeDescriptor(for: id, from: modes)
            let hasNotch = isBuiltIn && (
                (screen?.safeAreaInsets.top ?? 0) > 0 ||
                (current.map { c in Set(modes.filter { $0.width == c.width }.map(\.height)).count >= 2 } ?? false)
            )

            let existing = displays.first(where: { $0.id == id })
            let supportsDDC = existing?.supportsDDC ?? false
            let brightness: Double
            if isBuiltIn {
                brightness = brightnessController.getBuiltInBrightness(displayID: id) ?? 1.0
            } else {
                brightness = existing?.brightness ?? 1.0
            }

            let info = DisplayInfo(
                id: id,
                name: name,
                vendorNumber: CGDisplayVendorNumber(id),
                modelNumber: CGDisplayModelNumber(id),
                serialNumber: CGDisplaySerialNumber(id),
                isBuiltIn: isBuiltIn,
                isMain: isMain,
                hasNotch: hasNotch,
                bounds: bounds,
                rotation: rotation,
                currentMode: current,
                availableModes: modes,
                supportsDDC: supportsDDC,
                supportsDDCVolume: existing?.supportsDDCVolume ?? false,
                ddcMaxBrightness: existing?.ddcMaxBrightness ?? 100,
                ddcMaxVolume: existing?.ddcMaxVolume ?? 100,
                brightness: brightness,
                ddcVolume: existing?.ddcVolume ?? 50,
                isMuted: existing?.isMuted ?? false,
                usesSoftwareDimming: existing?.usesSoftwareDimming ?? !supportsDDC
            )
            updated.append(info)
        }

        // Built-in first, then main, then external by X origin
        displays = updated.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn { return lhs.isBuiltIn }
            if lhs.isMain != rhs.isMain { return lhs.isMain }
            return lhs.bounds.minX < rhs.bounds.minX
        }
        let activeSet = Set(displays.map(\.id))
        syncDisconnectedDisplays(excluding: activeSet)

        // Probe DDC off the main thread so UI and HID events never block.
        if !externalIDs.isEmpty {
            ddcController.probeExternalDisplays(externalIDs) { [weak self] results in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for (id, ddc) in results {
                        if let idx = self.displays.firstIndex(where: { $0.id == id }) {
                            self.displays[idx].supportsDDC = true
                            self.displays[idx].supportsDDCVolume = ddc.supportsVolume
                            self.displays[idx].ddcMaxBrightness = ddc.maxBrightness
                            self.displays[idx].ddcMaxVolume = ddc.maxVolume
                            self.displays[idx].usesSoftwareDimming = false
                            self.displays[idx].brightness = ddc.brightness
                            self.displays[idx].ddcVolume = ddc.volume
                            self.displays[idx].isMuted = ddc.muted
                            self.onDDCProbed?(self.displays[idx])
                        }
                    }
                }
            }
        }
    }

    func setBrightness(_ value: Double, for displayID: CGDirectDisplayID, isSyncAdjustment: Bool = false) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }) else { return }
        let clamped = max(0.0, min(1.0, value))
        displays[idx].brightness = clamped
        brightnessController.setBrightness(clamped, for: displays[idx])
        if !isSyncAdjustment && !displays[idx].isBuiltIn {
            onUserBrightnessChanged?(displays[idx], clamped)
        }
    }

    func setSoftwareDimming(_ enabled: Bool, for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }) else { return }
        displays[idx].usesSoftwareDimming = enabled
        brightnessController.setBrightness(displays[idx].brightness, for: displays[idx])
    }

    func setDDCVolume(_ volume: Int, for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }),
              displays[idx].supportsDDC,
              displays[idx].supportsDDCVolume else { return }
        let clamped = max(0, min(100, volume))
        displays[idx].ddcVolume = clamped
        let maxVol = max(1, displays[idx].ddcMaxVolume)
        let scaled = Int((Double(clamped) / 100.0 * Double(maxVol)).rounded())
        ddcController.writeVCP(displayID: displayID, code: .volume, value: scaled)
    }

    func toggleMute(for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }),
              displays[idx].supportsDDC,
              displays[idx].supportsDDCVolume else { return }
        let nextMuted = !displays[idx].isMuted
        displays[idx].isMuted = nextMuted
        ddcController.writeVCP(displayID: displayID, code: .mute, value: nextMuted ? 1 : 2)
    }

    func applyDisplayMode(_ mode: DisplayModeDescriptor, for displayID: CGDirectDisplayID) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        CGConfigureDisplayWithDisplayMode(config, displayID, mode.cgMode, nil)
        if CGCompleteDisplayConfiguration(config, .permanently) == .success {
            refreshDisplays()
        } else {
            CGCancelDisplayConfiguration(config)
        }
    }

    func applyOrigins(_ origins: [CGDirectDisplayID: CGPoint]) {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return }
        for (displayID, origin) in origins {
            CGConfigureDisplayOrigin(config, displayID, Int32(origin.x.rounded()), Int32(origin.y.rounded()))
        }
        if CGCompleteDisplayConfiguration(config, .permanently) == .success {
            refreshDisplays()
        } else {
            CGCancelDisplayConfiguration(config)
        }
    }

    private(set) var lastMirrorErrorCode: Int32?

    @discardableResult
    func setMirror(displayID: CGDirectDisplayID, mirrorOf masterID: CGDirectDisplayID) -> Bool {
        lastMirrorErrorCode = nil
        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let config else {
            lastMirrorErrorCode = beginErr.rawValue
            return false
        }
        let cfgErr = CGConfigureDisplayMirrorOfDisplay(config, displayID, masterID)
        if cfgErr != .success {
            lastMirrorErrorCode = cfgErr.rawValue
            CGCancelDisplayConfiguration(config)
            return false
        }
        let completeErr = CGCompleteDisplayConfiguration(config, .forSession)
        if completeErr == .success {
            refreshDisplays()
            return true
        } else {
            lastMirrorErrorCode = completeErr.rawValue
            CGCancelDisplayConfiguration(config)
            return false
        }
    }

    func setMainDisplay(_ newMainID: CGDirectDisplayID) {
        guard let newMain = displays.first(where: { $0.id == newMainID }) else { return }
        let offsetX = -newMain.bounds.origin.x
        let offsetY = -newMain.bounds.origin.y
        var shifted: [CGDirectDisplayID: CGPoint] = [:]
        for display in displays {
            shifted[display.id] = CGPoint(
                x: display.bounds.origin.x + offsetX,
                y: display.bounds.origin.y + offsetY
            )
        }
        applyOrigins(shifted)
    }

    func setRotation(_ angle: Int, for displayID: CGDirectDisplayID) {
        guard let setRotationFn else { return }
        let validAngle = [0, 90, 180, 270].contains(angle) ? angle : 0
        _ = setRotationFn(displayID, Int32(validAngle))
        refreshDisplays()
    }

    func setDisplayEnabled(_ enabled: Bool, for displayID: CGDirectDisplayID) {
        guard let configureEnabledFn, !togglingDisplayIDs.contains(displayID) else { return }

        if !enabled {
            // Never allow disconnecting the last active display.
            guard displays.count > 1,
                  let idx = displays.firstIndex(where: { $0.id == displayID }) else {
                return
            }
            let target = displays.remove(at: idx)
            if !disconnectedDisplays.contains(where: { $0.id == displayID }) {
                disconnectedDisplays.append(target)
            }
        } else {
            guard let idx = disconnectedDisplays.firstIndex(where: { $0.id == displayID }) else { return }
            let target = disconnectedDisplays.remove(at: idx)
            if !displays.contains(where: { $0.id == displayID }) {
                displays.append(target)
            }
        }

        togglingDisplayIDs.insert(displayID)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var config: CGDisplayConfigRef?
            var succeeded = false
            if CGBeginDisplayConfiguration(&config) == .success, let config {
                if configureEnabledFn(config, displayID, enabled) == 0,
                   CGCompleteDisplayConfiguration(config, .forSession) == .success {
                    succeeded = true
                } else {
                    CGCancelDisplayConfiguration(config)
                }
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.togglingDisplayIDs.remove(displayID)
                if !succeeded {
                    self.refreshDisplays()
                } else {
                    self.scheduleRefresh()
                }
            }
        }
    }

    /// Discovers physically connected external displays that were software-disabled
    /// (including across app restarts) via SkyLight's full display list and IOKit.
    private func syncDisconnectedDisplays(excluding activeSet: Set<CGDirectDisplayID>) {
        disconnectedDisplays.removeAll { activeSet.contains($0.id) }

        guard let getDisplayListFn else { return }
        var allIDs = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard getDisplayListFn(UInt32(allIDs.count), &allIDs, &count) == 0 else { return }

        let iokitProducts = connectedIOKitDisplayNames()
        var synced: [DisplayInfo] = []

        for id in allIDs.prefix(Int(count)) where !activeSet.contains(id) {
            guard CGDisplayIsBuiltin(id) == 0,
                  CGDisplayIsInMirrorSet(id) == 0 else { continue }
            let vendor = CGDisplayVendorNumber(id)
            let model = CGDisplayModelNumber(id)
            let serial = CGDisplaySerialNumber(id)
            guard (vendor != 0 || model != 0),
                  vendor != UInt32.max,
                  model != UInt32.max else {
                continue
            }

            let iokitMatch = iokitProducts.first { entry in
                entry.vendor == vendor && entry.model == model && (serial == 0 || entry.serial == 0 || entry.serial == serial)
            }

            // On Apple Silicon, IOMobileFramebufferShim lists only physically attached sinks.
            // If this display isn't among them, it was unplugged.
            guard let iokitMatch else {
                continue
            }

            let existing = disconnectedDisplays.first(where: { $0.id == id })
            if let existing {
                synced.append(existing)
            } else {
                let name = iokitMatch.name
                synced.append(DisplayInfo(
                    id: id,
                    name: name,
                    vendorNumber: vendor,
                    modelNumber: model,
                    serialNumber: serial,
                    isBuiltIn: false,
                    isMain: false,
                    hasNotch: false,
                    bounds: .zero,
                    rotation: 0,
                    currentMode: nil,
                    availableModes: [],
                    supportsDDC: false,
                    brightness: 1.0,
                    ddcVolume: 50,
                    isMuted: false,
                    usesSoftwareDimming: true
                ))
            }
        }

        disconnectedDisplays = synced
    }

    private func connectedIOKitDisplayNames() -> [(vendor: UInt32, model: UInt32, serial: UInt32, name: String)] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebufferShim"), &iter) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iter) }

        var results: [(vendor: UInt32, model: UInt32, serial: UInt32, name: String)] = []
        var service = IOIteratorNext(iter)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }
            guard let attrs = IORegistryEntryCreateCFProperty(service, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let prod = attrs["ProductAttributes"] as? [String: Any] else {
                continue
            }
            let vendor = (prod["LegacyManufacturerID"] as? NSNumber)?.uint32Value ?? 0
            let model = (prod["ProductID"] as? NSNumber)?.uint32Value ?? 0
            let serial = (prod["SerialNumber"] as? NSNumber)?.uint32Value ?? 0
            let name = (prod["ProductName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "External Display"
            if vendor != 0 || model != 0 {
                results.append((vendor, model, serial, name))
            }
        }
        return results
    }

    static let commonInputSources: [(code: Int, name: String)] = [
        (0x11, "HDMI 1"),
        (0x12, "HDMI 2"),
        (0x0F, "DisplayPort 1"),
        (0x10, "DisplayPort 2"),
        (0x1B, "USB-C")
    ]

    func setInputSource(_ code: Int, for displayID: CGDirectDisplayID) {
        guard let display = displays.first(where: { $0.id == displayID }), display.supportsDDC else { return }
        ddcController.writeVCP(displayID: displayID, code: .inputSource, value: code)
    }

    func displayUnderCursor() -> DisplayInfo? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
           let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let id = CGDirectDisplayID(num.uint32Value)
            if let match = displays.first(where: { $0.id == id }) {
                return match
            }
        }
        return displays.first
    }

    // MARK: - Notch & Logical Resolution Helpers

    func uniqueLogicalModes(for display: DisplayInfo) -> [DisplayModeDescriptor] {
        var byWidth: [Int: DisplayModeDescriptor] = [:]
        let sorted = display.availableModes.sorted { lhs, rhs in
            if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI }
            if lhs.refreshRate != rhs.refreshRate { return lhs.refreshRate > rhs.refreshRate }
            return lhs.height > rhs.height
        }
        for mode in sorted where byWidth[mode.width] == nil {
            byWidth[mode.width] = mode
        }
        return byWidth.values.sorted { $0.width < $1.width }
    }

    func uniqueResolutionModes(for display: DisplayInfo) -> (hidpi: [DisplayModeDescriptor], lodpi: [DisplayModeDescriptor]) {
        let preferredHz = display.currentMode?.refreshRate ?? 0
        struct ModeKey: Hashable {
            let width: Int
            let height: Int
            let isHiDPI: Bool
        }
        var bestByKey: [ModeKey: DisplayModeDescriptor] = [:]
        for mode in display.availableModes {
            let key = ModeKey(width: mode.width, height: mode.height, isHiDPI: mode.isHiDPI)
            if let existing = bestByKey[key] {
                if preferredHz > 0 {
                    let existingDiff = abs(existing.refreshRate - preferredHz)
                    let newDiff = abs(mode.refreshRate - preferredHz)
                    if newDiff < existingDiff {
                        bestByKey[key] = mode
                    }
                } else if mode.refreshRate > existing.refreshRate {
                    bestByKey[key] = mode
                }
            } else {
                bestByKey[key] = mode
            }
        }
        let sorted = bestByKey.values.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width > rhs.width }
            return lhs.height > rhs.height
        }
        var deduped: [DisplayModeDescriptor] = []
        for mode in sorted {
            if let last = deduped.last,
               last.width == mode.width,
               last.isHiDPI == mode.isHiDPI,
               abs(last.height - mode.height) <= 2 {
                continue
            }
            deduped.append(mode)
        }
        return (
            hidpi: deduped.filter(\.isHiDPI),
            lodpi: deduped.filter { !$0.isHiDPI }
        )
    }

    func isDefaultDisplayMode(_ mode: DisplayModeDescriptor, in display: DisplayInfo) -> Bool {
        guard !display.isBuiltIn else { return false }
        let hasHiDPI = display.availableModes.contains(where: \.isHiDPI)
        if hasHiDPI && !mode.isHiDPI {
            return false
        }
        if display.availableModes.contains(where: { $0.isHiDPI && $0.isDefault }) {
            return display.availableModes.contains {
                $0.width == mode.width && $0.height == mode.height && $0.isHiDPI == mode.isHiDPI && $0.isDefault
            }
        }
        if let rawDefault = display.availableModes.first(where: \.isDefault) {
            return mode.width == rawDefault.width && mode.height == rawDefault.height
        }
        return false
    }

    func isNoNotchVariant(_ mode: DisplayModeDescriptor, in display: DisplayInfo) -> Bool {
        guard display.isBuiltIn, display.hasNotch else { return false }
        return display.availableModes.contains {
            $0.width == mode.width && $0.isHiDPI == mode.isHiDPI && $0.height > mode.height
        }
    }

    func hasNotchVariants(for display: DisplayInfo) -> Bool {
        guard display.isBuiltIn, let current = display.currentMode else { return false }
        let heights = Set(display.availableModes.filter { $0.width == current.width }.map(\.height))
        return heights.count >= 2
    }

    func isNotchAreaIncluded(for display: DisplayInfo) -> Bool {
        guard let current = display.currentMode else { return true }
        let heights = display.availableModes.filter { $0.width == current.width }.map(\.height)
        guard let maxH = heights.max(), let minH = heights.min(), maxH != minH else { return true }
        return current.height == maxH
    }

    func setNotchAreaIncluded(_ included: Bool, for displayID: CGDirectDisplayID) {
        guard let display = displays.first(where: { $0.id == displayID }),
              let current = display.currentMode else { return }
        let matchingWidth = display.availableModes.filter {
            $0.width == current.width && $0.isHiDPI == current.isHiDPI
        }
        let targetHeight = included ? matchingWidth.map(\.height).max() : matchingWidth.map(\.height).min()
        if let targetHeight,
           let targetMode = matchingWidth.first(where: {
               $0.height == targetHeight && abs($0.refreshRate - current.refreshRate) < 1.0
           }) ?? matchingWidth.first(where: { $0.height == targetHeight }) {
            applyDisplayMode(targetMode, for: displayID)
        }
    }

    // MARK: - Configuration Protection

    func captureSnapshots() -> [String: ProtectedDisplaySnapshot] {
        var result: [String: ProtectedDisplaySnapshot] = [:]
        for display in displays {
            guard let mode = display.currentMode else { continue }
            result[display.uniqueKey] = ProtectedDisplaySnapshot(
                width: mode.width,
                height: mode.height,
                refreshRate: mode.refreshRate,
                isHiDPI: mode.isHiDPI,
                originX: display.bounds.origin.x,
                originY: display.bounds.origin.y
            )
        }
        return result
    }

    func restoreSnapshots(_ snapshots: [String: ProtectedDisplaySnapshot]) {
        var pendingOrigins: [CGDirectDisplayID: CGPoint] = [:]
        for display in displays {
            guard let snap = snapshots[display.uniqueKey] else { continue }
            if let current = display.currentMode,
               (current.width != snap.width || current.height != snap.height || abs(current.refreshRate - snap.refreshRate) > 0.5) {
                if let match = display.availableModes.first(where: {
                    $0.width == snap.width &&
                    $0.height == snap.height &&
                    $0.isHiDPI == snap.isHiDPI &&
                    abs($0.refreshRate - snap.refreshRate) < 1.0
                }) {
                    applyDisplayMode(match, for: display.id)
                }
            }
            if abs(display.bounds.origin.x - snap.originX) > 2 || abs(display.bounds.origin.y - snap.originY) > 2 {
                pendingOrigins[display.id] = CGPoint(x: snap.originX, y: snap.originY)
            }
        }
        if !pendingOrigins.isEmpty {
            applyOrigins(pendingOrigins)
        }
    }

    // MARK: - Private Helpers

    private func availableModes(for displayID: CGDirectDisplayID) -> [DisplayModeDescriptor] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let rawModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
            return []
        }

        var seen = Set<String>()
        var descriptors: [DisplayModeDescriptor] = []

        for mode in rawModes where mode.isUsableForDesktopGUI() {
            let isHiDPI = mode.pixelWidth > mode.width
            let hz = mode.refreshRate
            let key = "\(mode.width)x\(mode.height)@\(String(format: "%.2f", hz))-\(isHiDPI)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            descriptors.append(
                DisplayModeDescriptor(
                    id: mode.ioDisplayModeID,
                    width: mode.width,
                    height: mode.height,
                    pixelWidth: mode.pixelWidth,
                    pixelHeight: mode.pixelHeight,
                    refreshRate: hz,
                    isHiDPI: isHiDPI,
                    cgMode: mode
                )
            )
        }

        return descriptors.sorted { lhs, rhs in
            if lhs.width != rhs.width { return lhs.width > rhs.width }
            if lhs.height != rhs.height { return lhs.height > rhs.height }
            if lhs.isHiDPI != rhs.isHiDPI { return lhs.isHiDPI }
            return lhs.refreshRate > rhs.refreshRate
        }
    }

    private func currentModeDescriptor(for displayID: CGDirectDisplayID, from modes: [DisplayModeDescriptor]) -> DisplayModeDescriptor? {
        guard let cgMode = CGDisplayCopyDisplayMode(displayID) else { return nil }
        return modes.first(where: {
            $0.width == cgMode.width &&
            $0.height == cgMode.height &&
            abs($0.refreshRate - cgMode.refreshRate) < 0.02 &&
            $0.isHiDPI == (cgMode.pixelWidth > cgMode.width)
        })
    }

    func refreshRateModes(for display: DisplayInfo) -> [DisplayModeDescriptor] {
        guard let current = display.currentMode else { return [] }
        return display.availableModes
            .filter { $0.width == current.width && $0.height == current.height && $0.isHiDPI == current.isHiDPI && $0.refreshRate > 0 }
            .sorted { $0.refreshRate > $1.refreshRate }
    }

    private func scheduleRefresh() {
        refreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshDisplays()
            }
        }
        refreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func registerReconfigurationCallback() {
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        if CGDisplayRegisterReconfigurationCallback(Self.reconfigurationCallback, selfPtr) == .success {
            callbackRegistered = true
        }
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleRefresh()
            }
        }
    }

    nonisolated private static let reconfigurationCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo, !flags.contains(.beginConfigurationFlag) else { return }
        let manager = Unmanaged<DisplayManager>.fromOpaque(userInfo).takeUnretainedValue()
        Task { @MainActor in
            manager.scheduleRefresh()
        }
    }
}
