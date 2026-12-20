import AppKit

/// Frameless, transparent, aspect-ratio-aware NSWindow inspired by macOS iPhone Mirroring.
public final class FramelessWindow: NSWindow {
    /// When true, dragging anywhere on the background moves the window (e.g. onboarding card).
    /// When false (active mirroring), normal drags are forwarded to Android as touch/swipe,
    /// while Option+Drag or dragging the outer bezel moves the window.
    public var allowsBackgroundDrag: Bool = true {
        didSet {
            self.isMovableByWindowBackground = allowsBackgroundDrag
        }
    }

    /// Thickness (in points) of the outer bezel hit-zone that drags the window during mirroring.
    public var bezelDragMargin: CGFloat = 14

    /// Locked aspect ratio (width / height) while mirroring; nil unlocks free sizing (e.g. onboarding).
    public var lockedAspectRatio: CGSize? {
        didSet {
            if let ratio = lockedAspectRatio, ratio.width > 0, ratio.height > 0 {
                self.contentAspectRatio = ratio
            } else {
                self.resizeIncrements = NSSize(width: 1, height: 1)
            }
        }
    }

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovable = true
        self.isMovableByWindowBackground = true
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.minSize = NSSize(width: 220, height: 340)
        self.maxSize = NSSize(width: 1600, height: 1600)
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public func setAlwaysOnTop(_ enabled: Bool) {
        self.level = enabled ? .floating : .normal
    }

    /// Resizes the window to match the Android device's aspect ratio using the chosen scale mode:
    /// - `.fit`: Comfortable desktop fit (up to ~82% screen height).
    /// - `.realSize1to1`: True millimeter-for-millimeter 1:1 physical size using Mac CGDisplayScreenSize & Android DPI.
    /// - `.pixel1to1`: Native 1:1 macOS backing pixels.
    public func fitToDeviceAspect(
        videoSize: CGSize,
        bezelPadding: CGFloat,
        scaleMode: WindowScaleMode = .fit,
        deviceDPI: Int? = nil,
        animated: Bool = true
    ) {
        guard videoSize.width > 0, videoSize.height > 0 else { return }
        let targetScreen = self.screen ?? NSScreen.main
        let screenFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxHeight = screenFrame.height * 0.90
        let maxWidth = screenFrame.width * 0.90

        let aspect = videoSize.width / videoSize.height
        var targetWidth: CGFloat
        var targetHeight: CGFloat

        switch scaleMode {
        case .fit:
            targetHeight = min(screenFrame.height * 0.82, 820)
            targetWidth = targetHeight * aspect
            let fitMaxW = min(screenFrame.width * 0.82, 920)
            if targetWidth > fitMaxW {
                targetWidth = fitMaxW
                targetHeight = targetWidth / aspect
            }

        case .realSize1to1:
            let dpi = CGFloat(deviceDPI ?? 420)
            let phoneWidthMM = (videoSize.width / max(dpi, 120)) * 25.4
            let phoneHeightMM = (videoSize.height / max(dpi, 120)) * 25.4

            let macPointsPerMM = Self.pointsPerMillimeter(for: targetScreen)
            targetWidth = phoneWidthMM * macPointsPerMM
            targetHeight = phoneHeightMM * macPointsPerMM

        case .pixel1to1:
            let backingScale = targetScreen?.backingScaleFactor ?? 2.0
            targetWidth = videoSize.width / backingScale
            targetHeight = videoSize.height / backingScale
        }

        // Clamp within screen bounds while strictly preserving aspect ratio
        let availableW = max(240, maxWidth - bezelPadding * 2)
        let availableH = max(240, maxHeight - bezelPadding * 2)
        if targetHeight > availableH {
            targetHeight = availableH
            targetWidth = targetHeight * aspect
        }
        if targetWidth > availableW {
            targetWidth = availableW
            targetHeight = targetWidth / aspect
        }

        let totalWidth = max(220, round(targetWidth + bezelPadding * 2))
        let totalHeight = max(220, round(targetHeight + bezelPadding * 2))

        // Preserve window center
        let currentCenter = NSPoint(x: frame.midX, y: frame.midY)
        var newOrigin = NSPoint(
            x: round(currentCenter.x - totalWidth / 2),
            y: round(currentCenter.y - totalHeight / 2)
        )

        // Clamp within visible screen frame
        newOrigin.x = max(screenFrame.minX + 16, min(newOrigin.x, screenFrame.maxX - totalWidth - 16))
        newOrigin.y = max(screenFrame.minY + 16, min(newOrigin.y, screenFrame.maxY - totalHeight - 16))

        let newFrame = NSRect(origin: newOrigin, size: NSSize(width: totalWidth, height: totalHeight))
        self.lockedAspectRatio = NSSize(width: totalWidth, height: totalHeight)
        self.setFrame(newFrame, display: true, animate: animated)
    }

    /// Computes logical macOS points per physical millimeter for the active display (for true 1:1 physical scaling).
    private static func pointsPerMillimeter(for screen: NSScreen?) -> CGFloat {
        guard let screen,
              let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return 4.5 // ~114 PPI logical default
        }
        let displayID = CGDirectDisplayID(num.uint32Value)
        let mmSize = CGDisplayScreenSize(displayID)
        guard mmSize.width > 40, mmSize.height > 40 else {
            return 4.5
        }
        let ptsPerMMX = screen.frame.width / mmSize.width
        let ptsPerMMY = screen.frame.height / mmSize.height
        return (ptsPerMMX + ptsPerMMY) / 2.0
    }

    public func resizeToOnboarding(animated: Bool = true) {
        self.lockedAspectRatio = nil
        let targetSize = NSSize(width: 400, height: 560)
        let screenFrame = (self.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let center = NSPoint(x: frame.midX, y: frame.midY)
        var origin = NSPoint(
            x: round(center.x - targetSize.width / 2),
            y: round(center.y - targetSize.height / 2)
        )
        origin.x = max(screenFrame.minX + 20, min(origin.x, screenFrame.maxX - targetSize.width - 20))
        origin.y = max(screenFrame.minY + 20, min(origin.y, screenFrame.maxY - targetSize.height - 20))
        self.setFrame(NSRect(origin: origin, size: targetSize), display: true, animate: animated)
    }

    /// Intercepts Option+Drag anywhere or Bezel-area Drag to move the frameless window smoothly.
    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !allowsBackgroundDrag {
            let loc = event.locationInWindow
            let bounds = self.contentView?.bounds ?? NSRect(origin: .zero, size: frame.size)
            let isOptionPressed = event.modifierFlags.contains(.option)
            let inBezel =
                loc.x <= bezelDragMargin ||
                loc.x >= bounds.width - bezelDragMargin ||
                loc.y <= bezelDragMargin ||
                loc.y >= bounds.height - bezelDragMargin

            // Avoid hijacking corner resize handles (within 7pt of corners)
            let cornerZone: CGFloat = 7
            let nearLeft = loc.x <= cornerZone
            let nearRight = loc.x >= bounds.width - cornerZone
            let nearBottom = loc.y <= cornerZone
            let nearTop = loc.y >= bounds.height - cornerZone
            let isResizeEdge = (nearLeft || nearRight) && (nearBottom || nearTop)

            if isOptionPressed || (inBezel && !isResizeEdge) {
                self.performDrag(with: event)
                return
            }
        }
        super.sendEvent(event)
    }
}
