import SwiftUI
import AppKit

/// Transparent NSView overlay that initiates native macOS window drag when dragged (used on the hover top pill).
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleNSView {
        DragHandleNSView()
    }
    func updateNSView(_ nsView: DragHandleNSView, context: Context) {}

    final class DragHandleNSView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

public struct MirrorContentView: View {
    @ObservedObject var state: AppState
    @State private var isHoveringScreen: Bool = false
    @State private var isHoveringControls: Bool = false
    @State private var isControlBarExpanded: Bool = false

    public init(state: AppState) {
        self.state = state
    }

    private var showTopPill: Bool {
        isHoveringScreen || isHoveringControls || isControlBarExpanded
    }

    public var body: some View {
        Group {
            if state.connectionState.isMirroring {
                mirrorStageView
            } else {
                OnboardingView(state: state)
            }
        }
        .background(Color.clear)
    }

    private var mirrorStageView: some View {
        let innerRadius: CGFloat = state.activeFormFactor.screenCornerRadius
        let outerRadius: CGFloat = state.showBezel ? (innerRadius + 8) : innerRadius

        return ZStack {
            VideoDisplayView(
                displayLayer: state.videoDecoder.displayLayer,
                onMouseEvent: { event, localPoint, bounds in
                    state.inputHandler.handleMouseEvent(event, localPoint: localPoint, in: bounds)
                },
                onScrollEvent: { event, localPoint, bounds in
                    state.inputHandler.handleScrollEvent(event, localPoint: localPoint, in: bounds)
                },
                onKeyEvent: { event in
                    state.inputHandler.handleKeyEvent(event)
                },
                onHoverChanged: { hovering in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isHoveringScreen = hovering
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))

            // Top hover drag pill (iPhone Mirroring style — drag directly to move the frameless window)
            if case .streaming(let deviceName, _) = state.connectionState, showTopPill {
                VStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text(deviceName)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        if state.activeFormFactor != .standardPhone {
                            Text(state.activeFormFactor.displayLabel)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        if state.isPhoneScreenOff {
                            Image(systemName: "moon.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(Color.accentColor)
                        }
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                    .overlay(WindowDragHandle())
                    .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
                    .padding(.top, 10)
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isHoveringControls = hovering
                        }
                    }
                    .help("Drag to move window (or Option + Drag anywhere)")
                    Spacer()
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Middle-right toggle button + vertical expandable control bar (never blocks bottom nav/keyboard)
            if case .streaming = state.connectionState {
                HStack {
                    Spacer()
                    FloatingControlBar(
                        state: state,
                        isExpanded: $isControlBarExpanded,
                        onBack: { state.inputHandler.sendBack() },
                        onHome: { state.inputHandler.sendHome() },
                        onRecents: { state.inputHandler.sendRecents() },
                        onRotate: { state.inputHandler.sendRotate() },
                        onDisconnect: {
                            isControlBarExpanded = false
                            state.disconnect()
                        }
                    )
                    .padding(.trailing, 6)
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isHoveringControls = hovering
                        }
                    }
                }
            }

            if case .connecting(let deviceName, let step) = state.connectionState {
                connectionOverlay(title: "Connecting to \(deviceName)", subtitle: step)
            } else if case .reconnecting(let deviceName, let attempt) = state.connectionState {
                connectionOverlay(title: "Reconnecting to \(deviceName)", subtitle: "Attempt \(attempt) of 5...")
            }
        }
        .padding(state.bezelPadding)
        .background(
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.14), Color(white: 0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(state.showBezel ? 0.18 : 0.12), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: outerRadius, style: .continuous))
        .preferredColorScheme(.dark)
    }

    private func connectionOverlay(title: String, subtitle: String) -> some View {
        ZStack {
            Color.black.opacity(0.72)
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                    .tint(.white)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
                Button("Cancel") {
                    state.disconnect()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
    }
}
