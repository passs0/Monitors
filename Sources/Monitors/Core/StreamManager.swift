import MonitorsCore
import AppKit
import CoreMedia
import Foundation
import Observation
import ScreenCaptureKit

struct ShareableTarget: Identifiable, Hashable, @unchecked Sendable {
    enum Kind: Hashable {
        case display(SCDisplay)
        case window(SCWindow)
    }

    let id: String
    let title: String
    let subtitle: String
    let size: CGSize
    let kind: Kind

    static func == (lhs: ShareableTarget, rhs: ShareableTarget) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Manages ScreenCaptureKit PiP streaming for displays and windows with real-time Metal filters & 3D LUTs.
@MainActor
@Observable
final class StreamManager: NSObject {
    private(set) var availableTargets: [ShareableTarget] = []
    private(set) var isStreaming = false
    private(set) var activeTargetTitle: String?
    private(set) var activeLUTName: String?
    private(set) var lastError: String?
    private(set) var hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()

    func checkPermission() -> Bool {
        let granted = CGPreflightScreenCaptureAccess()
        hasScreenRecordingPermission = granted
        return granted
    }

    func requestPermission() {
        CGRequestScreenCaptureAccess()
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
    }

    var targetFPS: Int = 60
    var filterSettings = StreamFilterSettings() {
        didSet { filterProcessor?.updateSettings(filterSettings) }
    }

    @ObservationIgnored nonisolated(unsafe) private var filterProcessor: VideoFilterProcessor?
    private let videoQueue = DispatchQueue(label: "com.monitors.stream", qos: .userInteractive)

    private var stream: SCStream?
    private var previewWindow: StreamPreviewWindow?
    @ObservationIgnored nonisolated(unsafe) private var activeMetalLayer: CAMetalLayer?

    func refreshTargets(allowPrompt: Bool = false) async {
        let granted = checkPermission()
        if !granted && !allowPrompt {
            availableTargets = []
            return
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            var targets: [ShareableTarget] = []

            for display in content.displays {
                targets.append(
                    ShareableTarget(
                        id: "display-\(display.displayID)",
                        title: "Display \(display.displayID)",
                        subtitle: "\(display.width) × \(display.height)",
                        size: CGSize(width: display.width, height: display.height),
                        kind: .display(display)
                    )
                )
            }

            for window in content.windows {
                guard window.isOnScreen,
                      let appName = window.owningApplication?.applicationName,
                      !appName.isEmpty,
                      window.frame.width >= 120,
                      window.frame.height >= 120 else {
                    continue
                }
                let winTitle = (window.title?.isEmpty == false) ? window.title! : appName
                targets.append(
                    ShareableTarget(
                        id: "window-\(window.windowID)",
                        title: winTitle,
                        subtitle: appName,
                        size: window.frame.size,
                        kind: .window(window)
                    )
                )
            }

            availableTargets = targets
            hasScreenRecordingPermission = true
            lastError = nil
        } catch {
            hasScreenRecordingPermission = checkPermission()
            lastError = error.localizedDescription
        }
    }

    func startStreamingDisplay(displayID: CGDirectDisplayID) async {
        await refreshTargets(allowPrompt: true)
        if let target = availableTargets.first(where: {
            if case .display(let d) = $0.kind { return d.displayID == displayID }
            return false
        }) {
            await startStreaming(target: target)
        }
    }

    func startStreaming(target: ShareableTarget, fullscreenOnDisplayID: CGDirectDisplayID? = nil) async {
        await stopStreaming()
        if filterProcessor == nil {
            let processor = VideoFilterProcessor()
            processor.updateSettings(filterSettings)
            filterProcessor = processor
        }

        let filter: SCContentFilter
        switch target.kind {
        case .display(let display):
            filter = SCContentFilter(display: display, excludingWindows: [])
        case .window(let window):
            filter = SCContentFilter(desktopIndependentWindow: window)
        }

        let config = SCStreamConfiguration()
        config.width = Int(target.size.width * 2)
        config.height = Int(target.size.height * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, targetFPS)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.queueDepth = 4

        let targetScreen = fullscreenOnDisplayID.flatMap { targetID in
            NSScreen.screens.first { screen in
                guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    return false
                }
                return CGDirectDisplayID(num.uint32Value) == targetID
            }
        }

        let window = StreamPreviewWindow(title: "PiP · \(target.title)", aspectSize: target.size, fullscreenOn: targetScreen)
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        self.previewWindow = window
        self.activeMetalLayer = window.metalLayer

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
            try await scStream.startCapture()
            self.stream = scStream
            self.isStreaming = true
            self.activeTargetTitle = target.title
            self.lastError = nil
        } catch {
            window.close()
            self.previewWindow = nil
            self.lastError = error.localizedDescription
        }
    }

    func stopStreaming() async {
        if let stream {
            try? await stream.stopCapture()
            self.stream = nil
        }
        activeMetalLayer = nil
        previewWindow?.close()
        previewWindow = nil
        isStreaming = false
        activeTargetTitle = nil
    }

    func loadLUT(from url: URL) {
        do {
            let parsed = try LUTParser.parse(url: url)
            ensureFilterProcessor().setLUT(parsed)
            activeLUTName = parsed.name
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearLUT() {
        filterProcessor?.setLUT(nil)
        activeLUTName = nil
    }

    private func ensureFilterProcessor() -> VideoFilterProcessor {
        if let existing = filterProcessor {
            return existing
        }
        let processor = VideoFilterProcessor()
        processor.updateSettings(filterSettings)
        filterProcessor = processor
        return processor
    }
}

extension StreamManager: SCStreamOutput {
    nonisolated func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              let layer = activeMetalLayer,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        filterProcessor?.render(pixelBuffer: pixelBuffer, into: layer)
    }
}

extension StreamManager: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.lastError = error.localizedDescription
            await self?.stopStreaming()
        }
    }
}

extension StreamManager: NSWindowDelegate {
    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor [weak self] in
            if let stream = self?.stream {
                try? await stream.stopCapture()
                self?.stream = nil
            }
            self?.activeMetalLayer = nil
            self?.previewWindow = nil
            self?.isStreaming = false
            self?.activeTargetTitle = nil
        }
    }
}
