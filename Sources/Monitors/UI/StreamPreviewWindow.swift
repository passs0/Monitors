import AppKit
import Metal
import QuartzCore

/// Floating Picture-in-Picture Metal window for ScreenCaptureKit display/window streams.
/// Enforces Apple PiP min/max size limits and smoothly snaps to the nearest screen corner after dragging.
final class StreamPreviewWindow: NSWindow {
    let metalLayer = CAMetalLayer()

    private var snapWorkItem: DispatchWorkItem?
    private var isSnapping = false

    init(title: String, aspectSize: CGSize, fullscreenOn screen: NSScreen? = nil) {
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let ratio = aspectSize.width > 0 ? (aspectSize.height / aspectSize.width) : (9.0 / 16.0)

        let initialRect: NSRect
        let style: NSWindow.StyleMask
        if let screen {
            initialRect = screen.frame
            style = [.borderless]
        } else {
            let initialWidth: CGFloat = min(480, visible.width * 0.35)
            let initialHeight = max(160, (initialWidth * ratio).rounded())
            let margin: CGFloat = 20
            initialRect = NSRect(
                x: visible.maxX - initialWidth - margin,
                y: visible.minY + margin,
                width: initialWidth,
                height: initialHeight
            )
            style = [.titled, .closable, .resizable, .fullSizeContentView]
        }

        super.init(
            contentRect: initialRect,
            styleMask: style,
            backing: .buffered,
            defer: false
        )

        self.title = title
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isMovableByWindowBackground = (screen == nil)
        self.isOpaque = (screen != nil)
        self.backgroundColor = (screen != nil) ? .black : .clear
        self.level = (screen != nil) ? .normal : .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false

        if screen == nil {
            let minW: CGFloat = 240
            let minH = max(135, (minW * ratio).rounded())
            let maxW = max(minW, (visible.width * 0.65).rounded())
            let maxH = max(minH, (maxW * ratio).rounded())
            self.contentMinSize = NSSize(width: minW, height: minH)
            self.contentMaxSize = NSSize(width: maxW, height: maxH)
            self.contentAspectRatio = NSSize(width: max(1, aspectSize.width), height: max(1, aspectSize.height))

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWindowDidMove),
                name: NSWindow.didMoveNotification,
                object: self
            )
        }

        let container = MetalContainerView(metalLayer: metalLayer, cornerRadius: screen == nil ? 10 : 0)
        self.contentView = container
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleWindowDidMove() {
        guard !isSnapping else { return }
        snapWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.snapToNearestCornerIfReleased()
        }
        snapWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    private func snapToNearestCornerIfReleased() {
        // Wait until the user releases the mouse button before snapping.
        if NSEvent.pressedMouseButtons != 0 {
            let retry = DispatchWorkItem { [weak self] in
                self?.snapToNearestCornerIfReleased()
            }
            snapWorkItem = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: retry)
            return
        }

        guard let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let margin: CGFloat = 20
        let size = frame.size

        let corners: [NSPoint] = [
            NSPoint(x: visible.minX + margin, y: visible.minY + margin),                           // Bottom-Left
            NSPoint(x: visible.maxX - size.width - margin, y: visible.minY + margin),              // Bottom-Right
            NSPoint(x: visible.minX + margin, y: visible.maxY - size.height - margin),             // Top-Left
            NSPoint(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin) // Top-Right
        ]

        let currentOrigin = frame.origin
        guard let nearest = corners.min(by: {
            hypot($0.x - currentOrigin.x, $0.y - currentOrigin.y) < hypot($1.x - currentOrigin.x, $1.y - currentOrigin.y)
        }) else {
            return
        }

        if hypot(nearest.x - currentOrigin.x, nearest.y - currentOrigin.y) > 2 {
            isSnapping = true
            setFrame(NSRect(origin: nearest, size: size), display: true, animate: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.isSnapping = false
            }
        }
    }
}

private final class MetalContainerView: NSView {
    private let metalLayer: CAMetalLayer

    init(metalLayer: CAMetalLayer, cornerRadius: CGFloat) {
        self.metalLayer = metalLayer
        super.init(frame: .zero)
        self.wantsLayer = true
        self.metalLayer.device = MTLCreateSystemDefaultDevice()
        self.metalLayer.pixelFormat = .bgra8Unorm
        self.metalLayer.framebufferOnly = false
        self.metalLayer.cornerRadius = cornerRadius
        self.metalLayer.cornerCurve = .continuous
        self.metalLayer.masksToBounds = cornerRadius > 0
        self.metalLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        self.layer = self.metalLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(
            width: max(1, bounds.width * scale),
            height: max(1, bounds.height * scale)
        )
    }
}
