import AppKit
import SwiftUI

final class OverlayWindowController {
    private var panel: NSPanel?
    private weak var appState: AppState?

    init(appState: AppState) {
        self.appState = appState
    }

    func show() {
        guard let appState else { return }

        if panel == nil {
            let view = OverlayHUDView(state: appState)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 520, height: 240)

            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 240),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.ignoresMouseEvents = false
            p.isMovableByWindowBackground = true
            p.contentView = hosting
            self.panel = p
        }

        positionBottomCenter()
        panel?.alphaValue = 1.0
        panel?.orderFrontRegardless()
    }

    func hide(animated: Bool = true) {
        guard let panel else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 0.0
            }, completionHandler: {
                panel.orderOut(nil)
                panel.alphaValue = 1.0
            })
        } else {
            panel.orderOut(nil)
        }
    }

    private func positionBottomCenter() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        let x = frame.midX - panel.frame.width / 2
        let y = frame.minY + 34
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct OverlayHUDView: View {
    @ObservedObject var state: AppState

    private var hasText: Bool {
        !state.liveCommitted.isEmpty || !state.livePartial.isEmpty
    }

    private var showTranscript: Bool {
        hasText && (state.state.isRecording || state.state == .finishing)
    }

    private var combinedLength: Int {
        state.liveCommitted.count + state.livePartial.count
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)

            // Floating scalloped orb whose glow pulses with sound volume
            ScallopedOrbView(
                level: state.state.isRecording ? state.audioLevel : 0,
                state: state.state,
                isTranslating: state.isTranslatingMode
            )

            // Native SwiftUI Liquid Glass pill below the orb
            glassPill
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .frame(width: 520, height: 240, alignment: .bottom)
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: showTranscript)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: state.state)
    }

    @ViewBuilder
    private var glassPill: some View {
        let content = HStack(alignment: .center, spacing: 10) {
            if showTranscript {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        if state.isTranslatingMode {
                            let targetRTL = state.translateTarget.isRTL
                            VStack(alignment: targetRTL ? .trailing : .leading, spacing: 3) {
                                // Subtle live source caption
                                Text("\(state.liveCommitted)\(state.liveCommitted.isEmpty || state.livePartial.isEmpty ? "" : " ")\(state.livePartial)")
                                    .font(.system(size: 11.5, weight: .regular))
                                    .foregroundColor(.primary.opacity(0.48))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: state.isLiveTextRTL ? .trailing : .leading)
                                    .environment(\.layoutDirection, state.isLiveTextRTL ? .rightToLeft : .leftToRight)

                                // Prominent live translated caption
                                Text(state.liveTranslation.isEmpty ? "Translating to \(state.translateTarget.shortCode)…" : state.liveTranslation)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(state.liveTranslation.isEmpty ? .primary.opacity(0.55) : .primary)
                                    .lineSpacing(3)
                                    .multilineTextAlignment(targetRTL ? .trailing : .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: targetRTL ? .trailing : .leading)
                                    .environment(\.layoutDirection, targetRTL ? .rightToLeft : .leftToRight)

                                Color.clear
                                    .frame(height: 1)
                                    .id("bottom")
                            }
                            .padding(.vertical, 2)
                        } else {
                            VStack(alignment: state.isLiveTextRTL ? .trailing : .leading, spacing: 0) {
                                Text("\(Text(state.liveCommitted).foregroundColor(.primary))\(Text(state.liveCommitted.isEmpty || state.livePartial.isEmpty ? "" : " "))\(Text(state.livePartial).foregroundColor(.primary.opacity(0.5)))")
                                .font(.system(size: 14.5, weight: .medium))
                                .lineSpacing(3)
                                .multilineTextAlignment(state.isLiveTextRTL ? .trailing : .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: state.isLiveTextRTL ? .trailing : .leading)
                                .environment(\.layoutDirection, state.isLiveTextRTL ? .rightToLeft : .leftToRight)

                                Color.clear
                                    .frame(height: 1)
                                    .id("bottom")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .frame(maxWidth: 380, maxHeight: 96)
                    .onChange(of: combinedLength) {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: state.livePartial) {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: state.liveTranslation) {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    }
                }
            } else {
                Text(pillLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(1)
            }

            if state.state.isRecording {
                Button {
                    state.stopDictation()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.primary.opacity(0.88))
                            .frame(width: 24, height: 24)
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                            .frame(width: 8.5, height: 8.5)
                    }
                }
                .buttonStyle(.plain)
                .help("Stop & insert (\(state.selectedShortcut.label))")
            }
        }
        .padding(.leading, showTranscript ? 16 : 18)
        .padding(.trailing, state.state.isRecording ? 8 : 18)
        .padding(.vertical, showTranscript ? 10 : 8)

        let shape = RoundedRectangle(cornerRadius: showTranscript ? 22 : 999, style: .continuous)

        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: shape)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        }
    }

    private var pillLabel: String {
        switch state.state {
        case .recording:
            return state.isTranslatingMode ? "Listening → \(state.translateTarget.shortCode)" : "Listening"
        case .finishing: return "Finishing…"
        case .done(let msg): return msg
        case .loading: return "Loading…"
        case .error(let msg): return msg
        case .initializing: return "Starting…"
        case .idle: return "Ready"
        }
    }
}

private struct ScallopedOrbView: View {
    let level: Float
    let state: DictationState
    var isTranslating: Bool = false

    @State private var spinAngle: Double = 0

    private var clampedLevel: CGFloat {
        CGFloat(min(1.0, max(0.0, level)))
    }

    private var orbScale: CGFloat {
        state.isRecording ? 1.0 + clampedLevel * 0.14 : 1.0
    }

    private var glowRadius: CGFloat {
        state.isRecording ? 8 + clampedLevel * 28 : 10
    }

    private var glowOpacity: Double {
        state.isRecording ? 0.42 + Double(clampedLevel) * 0.52 : 0.35
    }

    private var primaryColors: [Color] {
        switch state {
        case .done:
            return [Color(red: 0.15, green: 0.85, blue: 0.55), Color(red: 0.04, green: 0.58, blue: 0.42)]
        case .error:
            return [Color(red: 1.0, green: 0.78, blue: 0.2), Color(red: 0.9, green: 0.48, blue: 0.1)]
        default:
            if isTranslating && state.isRecording {
                return [Color(red: 0.42, green: 0.58, blue: 1.0), Color(red: 0.54, green: 0.26, blue: 0.96)]
            }
            return [Color(red: 0.0, green: 0.76, blue: 0.92), Color(red: 0.0, green: 0.42, blue: 0.95)]
        }
    }

    var body: some View {
        ZStack {
            // Audio-reactive outer halo pulse
            if state.isRecording {
                ScallopedBadgeShape(lobes: 8, depth: 0.11)
                    .fill(
                        RadialGradient(
                            colors: [
                                primaryColors[0].opacity(glowOpacity * 0.8),
                                primaryColors[1].opacity(glowOpacity * 0.3),
                                .clear,
                            ],
                            center: .center,
                            startRadius: 8,
                            endRadius: 34 + clampedLevel * 22
                        )
                    )
                    .frame(width: 68 + clampedLevel * 28, height: 68 + clampedLevel * 28)
                    .rotationEffect(.degrees(-spinAngle * 0.5))
                    .blur(radius: 6 + clampedLevel * 8)
            }

            // Main scalloped gradient orb
            ScallopedBadgeShape(lobes: 8, depth: 0.10)
                .fill(
                    LinearGradient(
                        colors: primaryColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    ScallopedBadgeShape(lobes: 8, depth: 0.10)
                        .strokeBorder(.white.opacity(0.28), lineWidth: 1)
                )
                .frame(width: 58, height: 58)
                .rotationEffect(.degrees(spinAngle))
                .shadow(color: primaryColors[0].opacity(glowOpacity), radius: glowRadius, y: 2)
                .shadow(color: primaryColors[1].opacity(glowOpacity * 0.75), radius: glowRadius * 1.4, y: 4)

            // Crisp center icon
            centerGlyph
                .scaleEffect(1.0 + clampedLevel * 0.08)
        }
        .scaleEffect(orbScale)
        .animation(.easeOut(duration: 0.08), value: level)
        .onAppear {
            withAnimation(.linear(duration: 14).repeatForever(autoreverses: false)) {
                spinAngle = 360
            }
        }
    }

    @ViewBuilder
    private var centerGlyph: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.75))
        case .error:
            Image(systemName: "exclamationmark")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.78))
        case .finishing, .loading, .initializing:
            ProgressView()
                .controlSize(.small)
                .colorScheme(.dark)
        default:
            CuteBlobFaceView(level: clampedLevel, isRecording: state.isRecording)
        }
    }
}

struct CuteBlobFaceView: View {
    let level: CGFloat
    let isRecording: Bool

    @State private var isBlinking = false
    private let ink = Color(red: 0.05, green: 0.11, blue: 0.28).opacity(0.92)

    var body: some View {
        VStack(spacing: 4.5) {
            // Wide-open friendly eyes with tiny catchlights
            HStack(spacing: 10) {
                ForEach(0..<2, id: \.self) { _ in
                    ZStack(alignment: .topLeading) {
                        Ellipse()
                            .fill(ink)
                            .frame(width: 7, height: isBlinking ? 1.8 : 9.2)
                        if !isBlinking {
                            Circle()
                                .fill(Color.white.opacity(0.85))
                                .frame(width: 2.2, height: 2.2)
                                .offset(x: 1.6, y: 1.7)
                        }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.09), value: isBlinking)

            // Tiny reactive mouth (smiles gently when quiet, opens as you talk)
            if isRecording && level > 0.08 {
                Capsule()
                    .fill(ink)
                    .frame(
                        width: 6.5 + level * 4.5,
                        height: 3.5 + level * 6.5
                    )
                    .animation(.easeOut(duration: 0.07), value: level)
            } else {
                SmileMouthShape()
                    .stroke(ink, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                    .frame(width: 11, height: 4.5)
            }
        }
        .offset(y: 1)
        .onAppear {
            scheduleNextBlink()
        }
    }

    private func scheduleNextBlink() {
        let delay = Double.random(in: 2.6...5.2)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            isBlinking = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
                isBlinking = false
                scheduleNextBlink()
            }
        }
    }
}

private struct SmileMouthShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.maxY + 1.5)
        )
        return path
    }
}

struct ScallopedBadgeShape: InsettableShape {
    var lobes: Int = 8
    var depth: CGFloat = 0.10
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> ScallopedBadgeShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = max(0, min(rect.width, rect.height) / 2 - insetAmount)
        let samples = 128
        var points: [CGPoint] = []
        points.reserveCapacity(samples)

        for i in 0..<samples {
            let angle = (Double(i) / Double(samples)) * 2.0 * .pi
            let wave = cos(Double(lobes) * angle)
            let r = baseRadius * (1.0 - depth + depth * CGFloat(wave))
            let x = center.x + r * CGFloat(cos(angle))
            let y = center.y + r * CGFloat(sin(angle))
            points.append(CGPoint(x: x, y: y))
        }

        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for p in points.dropFirst() {
            path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }
}
