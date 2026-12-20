import SwiftUI
import AppKit
import AVFoundation

/// NSView hosting AVSampleBufferDisplayLayer with interactive input hooks (mouse, scroll, keyboard, hover).
public final class VideoCanvasNSView: NSView {
    public let displayLayer: AVSampleBufferDisplayLayer
    public var onMouseEvent: ((NSEvent, CGPoint, CGRect) -> Void)?
    public var onScrollEvent: ((NSEvent, CGPoint, CGRect) -> Void)?
    public var onKeyEvent: ((NSEvent) -> Bool)?
    public var onHoverChanged: ((Bool) -> Void)?

    private var trackingArea: NSTrackingArea?

    public init(displayLayer: AVSampleBufferDisplayLayer) {
        self.displayLayer = displayLayer
        super.init(frame: .zero)
        self.wantsLayer = true
        self.layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        displayLayer.frame = bounds
        self.layer?.addSublayer(displayLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var acceptsFirstResponder: Bool { true }
    public override var isFlipped: Bool { false }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncDisplayLayerFrame()
    }

    public override func layout() {
        super.layout()
        syncDisplayLayerFrame()
    }

    private func syncDisplayLayerFrame() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    public override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let local = convert(event.locationInWindow, from: nil)
        onMouseEvent?(event, local, bounds)
    }

    public override func mouseDragged(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onMouseEvent?(event, local, bounds)
    }

    public override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onMouseEvent?(event, local, bounds)
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let local = convert(event.locationInWindow, from: nil)
        onMouseEvent?(event, local, bounds)
    }

    public override func rightMouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onMouseEvent?(event, local, bounds)
    }

    public override func scrollWheel(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        onScrollEvent?(event, local, bounds)
    }

    public override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) != true {
            super.keyDown(with: event)
        }
    }

    public override func keyUp(with event: NSEvent) {
        if onKeyEvent?(event) != true {
            super.keyUp(with: event)
        }
    }
}

public struct VideoDisplayView: NSViewRepresentable {
    public let displayLayer: AVSampleBufferDisplayLayer
    public var onMouseEvent: ((NSEvent, CGPoint, CGRect) -> Void)?
    public var onScrollEvent: ((NSEvent, CGPoint, CGRect) -> Void)?
    public var onKeyEvent: ((NSEvent) -> Bool)?
    public var onHoverChanged: ((Bool) -> Void)?

    public init(
        displayLayer: AVSampleBufferDisplayLayer,
        onMouseEvent: ((NSEvent, CGPoint, CGRect) -> Void)? = nil,
        onScrollEvent: ((NSEvent, CGPoint, CGRect) -> Void)? = nil,
        onKeyEvent: ((NSEvent) -> Bool)? = nil,
        onHoverChanged: ((Bool) -> Void)? = nil
    ) {
        self.displayLayer = displayLayer
        self.onMouseEvent = onMouseEvent
        self.onScrollEvent = onScrollEvent
        self.onKeyEvent = onKeyEvent
        self.onHoverChanged = onHoverChanged
    }

    public func makeNSView(context: Context) -> VideoCanvasNSView {
        let view = VideoCanvasNSView(displayLayer: displayLayer)
        view.onMouseEvent = onMouseEvent
        view.onScrollEvent = onScrollEvent
        view.onKeyEvent = onKeyEvent
        view.onHoverChanged = onHoverChanged
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    public func updateNSView(_ nsView: VideoCanvasNSView, context: Context) {
        nsView.onMouseEvent = onMouseEvent
        nsView.onScrollEvent = onScrollEvent
        nsView.onKeyEvent = onKeyEvent
        nsView.onHoverChanged = onHoverChanged
    }
}
