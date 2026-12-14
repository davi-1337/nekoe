import SwiftUI

enum Paint {
    static let background = Color(hex: 0xfff8ed)
    static let bright = Color(hex: 0x49304d)
    static let text = Color(hex: 0x593953)
    static let secondary = Color(hex: 0x806177)
    static let line = Color(hex: 0xeed8cc)
    static let well = Color(hex: 0xffe6da)
    static let sky = Color(hex: 0xaf395c)
    static let mint = Color(hex: 0x226f68)
    static let honey = Color(hex: 0x97502e)
    static let pink = Color(hex: 0xaf3656)
    static let panel = CGSize(width: 448, height: 490)
    static let hud = CGSize(width: 402, height: 126)
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255,
                  blue: Double(hex & 255)/255, opacity: 1)
    }
}

enum Lettering {
    static let logo: CGImage = {
        var canvas = Grid(44, 11)
        canvas.sprite([
            "........................................+...",
            "##...##.........##.....................+++..",
            "###..##.........##...................++w+++.",
            "###..##.........##..##.................+++..",
            "####.##..####...##.##...####...####.....+...",
            "##.####.##..##..####...##..##.##..##........",
            "##..###.######..###....##..##.######........",
            "##..###.##......####...##..##.##............",
            "##...##..#####..##.##...####...#####........",
            "................##..##......................",
            "............................................"
        ], ["#":0xd84f7e,"+":0xf39a48, "w":0xffca58], x: 0, y: 0)
        return canvas.image()
    }()
}

struct Pixel: View {
    let source: CGImage
    let scale: CGFloat
    init(_ image: CGImage, _ scale: CGFloat = 2) {
        self.source = image
        self.scale = scale
    }
    var body: some View {
        Image(decorative: source, scale: 1).interpolation(.none).resizable()
            .frame(width: CGFloat(source.width) * scale, height: CGFloat(source.height) * scale)
    }
}

struct Press: ButtonStyle {
    var tint: Color = Paint.bright
    func makeBody(configuration: Configuration) -> some View {
        PressView(configuration: configuration, tint: tint)
    }
    private struct PressView: View {
        let configuration: Configuration
        let tint: Color
        @SwiftUI.State private var hover = false
        @Environment(\.isEnabled) private var active
        @Environment(\.accessibilityReduceMotion) private var reduced
        var body: some View {
            configuration.label.contentShape(Rectangle())
                .foregroundStyle(hover ? Paint.sky : tint)
                .opacity(active ? configuration.isPressed ? 0.7 : 1 : 0.5)
                .scaleEffect(configuration.isPressed && !reduced ? 0.965 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { hover = $0 }
        }
    }
}

struct SmallKey: View {
    let name: String
    var compact = false
    var body: some View {
        Text(name)
            .font(Paint.mono(compact ? 11 : 16, .semibold)).lineLimit(1)
            .foregroundStyle(compact ? Paint.text : Paint.honey)
            .padding(.horizontal, compact ? 5 : 9)
            .frame(height: compact ? 19 : 28)
            .background {
                let shape = RoundedRectangle(cornerRadius: compact ? 5 : 7)
                shape.fill(compact ? Paint.line : Color(hex: 0xdf997b)).offset(y: compact ? 1 : 2.5)
                shape.fill(compact ? Paint.background : Color(hex: 0xffe0bd))
                shape.stroke((compact ? Paint.text : Paint.honey).opacity(0.32), lineWidth: 1)
            }
    }
}

struct IconKey: View {
    let symbol: String
    let hint: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold)).frame(width: 29, height: 29)
                .background(Paint.background.opacity(0.93), in: Circle())
                .overlay(Circle().stroke(Paint.bright.opacity(0.24), lineWidth: 1))
        }
        .buttonStyle(Press()).help(hint).accessibilityLabel(hint)
    }
}

struct Separator: View {
    var body: some View { Rectangle().fill(Paint.line).frame(height: 1) }
}

struct RoofView: View {
    var animate: Bool
    var stillFrame: Int?
    var happy: Bool
    var hint: String
    @Environment(\.accessibilityReduceMotion) private var reduced
    @SwiftUI.State private var lastTap: Date? = nil

    var body: some View {
        let moving = animate && !reduced && stillFrame == nil
        TimelineView(.animation(minimumInterval: 0.125, paused: !moving)) { time in
            let f = stillFrame ?? (moving ? Int(time.date.timeIntervalSinceReferenceDate * 8) % 4096 : 3)
            let tick = lastTap.map { Int(time.date.timeIntervalSince($0) * 8) } ?? -1
            ZStack {
                Pixel(Rooftop.base)
                Pixel(Rooftop.actors(f, happy || (tick >= 0 && tick < 18) ? .happy : .resting,
                                     comet: moving ? tick : -1))
            }
            .contentShape(Rectangle())
            .onTapGesture {
                lastTap = Date()
                if !moving { DispatchQueue.main.asyncAfter(deadline: .now()+1.2) { lastTap = nil } }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { lastTap = Date() }
    }
}

struct LightSwitch: View {
    @Binding var enabled: Bool
    let title: String
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        Button { enabled.toggle() } label: {
            Capsule().fill(enabled ? Color(hex: 0x52af98) : Color(hex: 0xe0c9c3))
                .frame(width: 36, height: 21)
                .overlay(Capsule().strokeBorder(Paint.bright.opacity(0.34), lineWidth: 1))
                .overlay(alignment: enabled ? .trailing : .leading) {
                    Circle().fill(Paint.background)
                        .frame(width: 15, height: 15).padding(3)
                }
                .animation(reduced ? nil : .easeOut(duration: 0.14), value: enabled)
                .frame(height: 28)
        }
        .buttonStyle(Press()).accessibilityLabel(title)
        .accessibilityValue(enabled ? Text("1") : Text("0"))
        .accessibilityAddTraits(enabled ? .isSelected : [])
    }
}
