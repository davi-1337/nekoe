import SwiftUI

// This panel is never key, never main, and is completely transparent to
// clicks. It is safe to position it above a selection in another app.
final class MeterWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    init() {
        super.init(contentRect: CGRect(origin: .zero, size: Paint.hud),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        hasShadow = false
        level = .statusBar
        isFloatingPanel = true
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isMovable = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        animationBehavior = .none
    }

    func present() {
        if !isVisible {
            let active = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            guard let rect = active?.visibleFrame else { return }
            setFrameOrigin(NSPoint(x: floor(rect.midX - frame.width/2), y: rect.minY+8))
            orderFrontRegardless()
        }
    }
}

struct MeterContent: View {
    @ObservedObject var meter: Meter
    @ObservedObject var state: State
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var caption: String {
        switch meter.stage {
        case .listening, .editing, .transcribing:
            guard state.live else { return "" }
            return meter.caption.count > 75 ? "…" + meter.caption.suffix(72) : meter.caption
        default: return ""
        }
    }

    private var mascot: Mascot.Mood {
        switch meter.stage {
        case .sent: return .happy
        case .listening: return .speaking
        case .editing, .transcribing: return .thinking
        default: return .resting
        }
    }

    private var moving: Bool {
        state.animate && !reduced && state.frozenFrame == nil && meter.stage != .hidden
    }

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            if !caption.isEmpty {
                Text(caption).font(Paint.font(14, .semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center).lineSpacing(2)
                    .foregroundStyle(Paint.bright).padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Paint.background, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Paint.bright.opacity(0.20)))
                    .compositingGroup().shadow(color: Paint.bright.opacity(0.12), radius: 5, y: 2)
                    .transition(.opacity)
            }
            if meter.stage != .hidden {
                TimelineView(.animation(minimumInterval: 0.125, paused: !moving)) { context in
                    let frame = state.frozenFrame ?? (moving ? Int(context.date.timeIntervalSinceReferenceDate * 8) : 0)
                    HStack(spacing: 13) {
                        Pixel(Mascot.face(mascot, frame), 1.5)
                        switch meter.stage {
                        case .listening:
                            bars
                            Text(String(format: "%d:%02d", meter.seconds/60, meter.seconds%60))
                                .font(Paint.mono(12, .medium))
                                .foregroundStyle(meter.seconds > 80 ? Paint.honey : Paint.text)
                        case .transcribing, .editing:
                            let label = !state.ready ? state.l("Carregando", "Loading") :
                                meter.stage == .editing ? state.l("Corrigindo", "Polishing") :
                                state.l("Transcrevendo", "Transcribing")
                            Text(label)
                            HStack(spacing: 3) {
                                ForEach(0..<3, id: \.self) { index in
                                    Circle().fill(Paint.honey).frame(width: 4, height: 4)
                                        .opacity(!moving || frame / 2 % 3 == index ? 1 : 0.3)
                                }
                            }
                        case .sent:
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(Paint.mint)
                        case .tip(let message):
                            Text(message).lineLimit(1).minimumScaleFactor(0.8)
                        case .hidden:
                            EmptyView()
                        }
                    }
                    .foregroundStyle(Paint.bright).font(Paint.font(14, .semibold))
                    .frame(height: 44).padding(.horizontal, 16)
                    .background(Paint.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(Paint.bright.opacity(0.34), lineWidth: 1))
                    .compositingGroup().shadow(color: Paint.bright.opacity(0.16), radius: 6, y: 3)
                }
                .transition(.scale(scale: 0.87).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 13)
        .frame(width: Paint.hud.width, height: Paint.hud.height)
        .animation(moving ? .snappy(duration: 0.19) : nil, value: caption.isEmpty)
        .animation(moving ? .snappy(duration: 0.22) : nil, value: meter.stage)
    }

    private var bars: some View {
        HStack(spacing: 2) {
            ForEach(meter.bars.indices, id: \.self) { index in
                Capsule().fill(Color(hex: Grid.blend(0xd64778, 0xf08f47, Double(index)/24)))
                    .frame(width: 2, height: 3+CGFloat(meter.bars[index])*21)
            }
        }
        .frame(height: 26)
        .animation(moving ? .linear(duration: 0.065) : nil, value: meter.bars)
        .accessibilityHidden(true)
    }
}
