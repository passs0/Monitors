import AppKit
import ApplicationServices
import Carbon
import ObjectiveC.runtime
import Observation
import SwiftUI

/// Registers global Carbon hotkeys (Option+Command+Arrows) and intercepts F1/F2 brightness keys
/// when the cursor is on an external monitor, showing Apple's native OSD HUD.
@MainActor
@Observable
final class HotkeyOSDService {
    var onAdjustExternalBrightness: ((Double) -> (displayID: CGDirectDisplayID, name: String, value: Double)?)?
    var onAdjustExternalVolume: ((Int) -> (displayID: CGDirectDisplayID, name: String, value: Double, muted: Bool)?)?
    var useModernHUD: Bool = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26

    private(set) var isAccessibilityGranted: Bool = AXIsProcessTrusted()
    private(set) var isMediaKeyTapActive: Bool = false

    @ObservationIgnored private var hotKeyRefs: [EventHotKeyRef] = []
    @ObservationIgnored private var eventHandlerRef: EventHandlerRef?
    @ObservationIgnored private var mediaKeyTap: CFMachPort?
    @ObservationIgnored private var mediaKeySource: CFRunLoopSource?
    @ObservationIgnored private var osdPanel: NSPanel?
    @ObservationIgnored private var hideWorkItem: DispatchWorkItem?
    @ObservationIgnored private var hasPromptedThisSession = false

    @ObservationIgnored private static weak var sharedInstance: HotkeyOSDService?

    var hasAccessibilityPermission: Bool {
        let trusted = AXIsProcessTrusted()
        isAccessibilityGranted = trusted
        return trusted
    }

    func requestAccessibilityPermission(showFallbackAlert: Bool = false) {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        if !trusted && showFallbackAlert && !hasPromptedThisSession {
            hasPromptedThisSession = true
            let alert = NSAlert()
            alert.messageText = "Accessibility Permission Required"
            alert.informativeText = "Monitors needs Accessibility permission to intercept F1/F2 brightness keys when your cursor is on an external monitor."
            alert.addButton(withTitle: "Open Privacy Settings…")
            alert.addButton(withTitle: "Not Now")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            registerHotkeys()
            startMediaKeyTapIfTrusted()
        } else {
            unregisterHotkeys()
            stopMediaKeyTap()
        }
    }

    func startMediaKeyTapIfTrusted() {
        let trusted = AXIsProcessTrusted()
        isAccessibilityGranted = trusted
        guard mediaKeyTap == nil, trusted else {
            isMediaKeyTapActive = (mediaKeyTap != nil)
            return
        }
        Self.sharedInstance = self

        let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = HotkeyOSDService.sharedInstance?.mediaKeyTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }
            guard type.rawValue == 14,
                  let nsEvent = NSEvent(cgEvent: event),
                  nsEvent.subtype.rawValue == 8 else {
                return Unmanaged.passUnretained(event)
            }

            let data1 = nsEvent.data1
            let keyCode = (data1 & 0xFFFF0000) >> 16
            let keyFlags = data1 & 0x0000FFFF
            let keyState = (keyFlags & 0xFF00) >> 8
            let isDown = (keyState == 0x0A)

            // NX_KEYTYPE_BRIGHTNESS_UP = 2, NX_KEYTYPE_BRIGHTNESS_DOWN = 3
            guard keyCode == 2 || keyCode == 3 else {
                return Unmanaged.passUnretained(event)
            }

            // Lock-free CoreGraphics check so the HID tap never touches @MainActor.
            var hitDisplay: CGDirectDisplayID = 0
            var hitCount: UInt32 = 0
            let err = CGGetDisplaysWithPoint(event.location, 1, &hitDisplay, &hitCount)
            let onExternal = (err == .success && hitCount > 0 && CGDisplayIsBuiltin(hitDisplay) == 0)
            guard onExternal else {
                return Unmanaged.passUnretained(event)
            }

            if isDown {
                let delta = (keyCode == 2) ? 0.0625 : -0.0625
                Task { @MainActor in
                    HotkeyOSDService.sharedInstance?.adjustExternalBrightnessWithOSD(delta: delta)
                }
            }
            return nil // Consume so macOS does not dim the built-in display
        }

        if let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            mediaKeyTap = tap
            mediaKeySource = source
            isMediaKeyTapActive = true
        }
    }

    private func stopMediaKeyTap() {
        if let source = mediaKeySource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            mediaKeySource = nil
        }
        if let tap = mediaKeyTap {
            CFMachPortInvalidate(tap)
            mediaKeyTap = nil
        }
        isMediaKeyTapActive = false
    }

    private func adjustExternalBrightnessWithOSD(delta: Double) {
        if let result = onAdjustExternalBrightness?(delta) {
            if useModernHUD || !showNativeOSD(image: 1, displayID: result.displayID, progress: result.value) {
                showOSD(
                    symbol: delta >= 0 ? "sun.max.fill" : "sun.min.fill",
                    title: result.name,
                    progress: result.value,
                    displayID: result.displayID
                )
            }
        }
    }

    private func registerHotkeys() {
        guard hotKeyRefs.isEmpty else { return }
        Self.sharedInstance = self

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handler: EventHandlerUPP = { _, eventRef, _ -> OSStatus in
            guard let eventRef else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr else { return err }
            Task { @MainActor in
                HotkeyOSDService.sharedInstance?.handleHotKey(id: hotKeyID.id)
            }
            return noErr
        }

        InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventSpec, nil, &eventHandlerRef)

        let modifiers = UInt32(optionKey | cmdKey)
        let bindings: [(id: UInt32, keyCode: UInt32)] = [
            (1, UInt32(kVK_UpArrow)),
            (2, UInt32(kVK_DownArrow)),
            (3, UInt32(kVK_RightArrow)),
            (4, UInt32(kVK_LeftArrow))
        ]

        for binding in bindings {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: 0x4455544C, id: binding.id)
            if RegisterEventHotKey(binding.keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeyRefs.append(ref)
            }
        }
    }

    private func unregisterHotkeys() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func handleHotKey(id: UInt32) {
        switch id {
        case 1:
            adjustExternalBrightnessWithOSD(delta: 0.08)
        case 2:
            adjustExternalBrightnessWithOSD(delta: -0.08)
        case 3:
            if let result = onAdjustExternalVolume?(8) {
                let img: Int64 = result.muted ? 4 : 3
                if useModernHUD || !showNativeOSD(image: img, displayID: result.displayID, progress: result.muted ? 0 : result.value) {
                    showOSD(
                        symbol: result.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        title: result.name,
                        progress: result.muted ? 0 : result.value,
                        displayID: result.displayID
                    )
                }
            }
        case 4:
            if let result = onAdjustExternalVolume?(-8) {
                let isZeroOrMuted = result.muted || result.value <= 0.001
                let img: Int64 = isZeroOrMuted ? 4 : 3
                if useModernHUD || !showNativeOSD(image: img, displayID: result.displayID, progress: result.muted ? 0 : result.value) {
                    showOSD(
                        symbol: isZeroOrMuted ? "speaker.slash.fill" : "speaker.wave.1.fill",
                        title: result.name,
                        progress: result.muted ? 0 : result.value,
                        displayID: result.displayID
                    )
                }
            }
        default:
            break
        }
    }

    @discardableResult
    private func showNativeOSD(image: Int64, displayID: CGDirectDisplayID, progress: Double) -> Bool {
        guard dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_NOW) != nil,
              let cls: AnyClass = NSClassFromString("OSDManager") else {
            return false
        }
        let sharedSel = NSSelectorFromString("sharedManager")
        guard let shared = (cls as AnyObject).perform(sharedSel)?.takeUnretainedValue() else {
            return false
        }
        let showSel = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
        guard let method = class_getInstanceMethod(cls, showSel) else {
            return false
        }
        typealias ShowOSDFn = @convention(c) (AnyObject, Selector, Int64, CGDirectDisplayID, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
        let fn = unsafeBitCast(method_getImplementation(method), to: ShowOSDFn.self)
        let clamped = max(0.0, min(1.0, progress))
        let filled = UInt32((clamped * 16.0).rounded())
        fn(shared, showSel, image, displayID, 0x1f4, 1000, filled, 16, false)
        return true
    }

    func showOSD(symbol: String, title: String, progress: Double, displayID: CGDirectDisplayID? = nil) {
        let targetScreen: NSScreen? = if let displayID {
            NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
            })
        } else {
            nil
        }
        let mouse = NSEvent.mouseLocation
        let screen = targetScreen
            ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let size = NSSize(width: 268, height: 54)
        let origin: NSPoint
        if let screen {
            origin = NSPoint(
                x: screen.visibleFrame.maxX - size.width - 16,
                y: screen.visibleFrame.maxY - size.height - 12
            )
        } else {
            origin = NSPoint(x: 400, y: 800)
        }

        let panel: NSPanel
        if let existing = osdPanel {
            panel = existing
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
        } else {
            panel = NSPanel(
                contentRect: NSRect(origin: origin, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .statusBar
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.hasShadow = true
            osdPanel = panel
        }

        panel.contentView = NSHostingView(rootView: OSDHUDView(symbol: symbol, title: title, progress: progress))
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                self.osdPanel?.animator().alphaValue = 0.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
                if self?.osdPanel?.alphaValue == 0.0 {
                    self?.osdPanel?.orderOut(nil)
                }
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }
}

private struct OSDHUDView: View {
    let symbol: String
    let title: String
    let progress: Double

    var body: some View {
        let clamped = max(0.0, min(1.0, progress))
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text("\(Int((clamped * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.16))
                        Capsule()
                            .fill(Color.primary.opacity(0.88))
                            .frame(width: max(0, geo.size.width * clamped))
                    }
                }
                .frame(height: 5)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 268, height: 54)
        .appleGlassSurface(in: Capsule())
    }
}
