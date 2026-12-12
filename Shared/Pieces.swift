import HealthyPawsKit
import SwiftUI

// What the window's pages and the menu bar panel both draw with: paw-print buttons for what to do next, icon tiles in
// HealthyPaws' colours, and the pug on its glowing disc.

/// The one thing to do next on a page, such as Quick Scan or Stop: a capsule with a paw print, set beside what it acts
/// on. `busy` swaps the paw for a spinner, while what it started is under way.
struct PawButton: View {
    enum Look {
        /// White on a backdrop: the thing to do.
        case white
        /// Frosted on a backdrop: for Stop.
        case frosted
        /// HealthyPaws' green, on a light or dark panel.
        case green
        /// Orange and red, on the menu bar panel: the System Scan and the Deep Scan.
        case orange, red
    }

    let title: String
    var symbol = "pawprint.fill"
    var look = Look.white
    var busy = false
    /// The menu bar panel's size, a step smaller than a window's.
    var compact = false
    /// As wide as it's given, so buttons side by side are the same size.
    var wide = false
    let action: () -> Void

    init(_ title: String, symbol: String = "pawprint.fill", look: Look = .white, busy: Bool = false,
         compact: Bool = false, wide: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.look = look
        self.busy = busy
        self.compact = compact
        self.wide = wide
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(PawButtonStyle(symbol: symbol, look: look, busy: busy, compact: compact, wide: wide))
    }
}

private struct PawButtonStyle: ButtonStyle {
    let symbol: String
    let look: PawButton.Look
    let busy: Bool
    let compact: Bool
    let wide: Bool

    func makeBody(configuration: Configuration) -> some View {
        PawCapsule(label: configuration.label, symbol: symbol, look: look, busy: busy, compact: compact, wide: wide,
                   pressed: configuration.isPressed)
    }
}

private struct PawCapsule<Label: View>: View {
    let label: Label
    let symbol: String
    let look: PawButton.Look
    let busy: Bool
    let compact: Bool
    let wide: Bool
    let pressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    private var ink: Color { look == .white ? Theme.pawInk : .white }

    var body: some View {
        HStack(spacing: compact ? 7 : 9) {
            if busy {
                ProgressView().controlSize(.small).tint(ink)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 12 : 15, weight: .bold))
                    .foregroundStyle(look == .white ? Theme.pawPrint : .white)
            }
            label.font(.system(size: compact ? 13.5 : 16, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        // A paw button is at least as wide as what it says, and never wraps.
        .fixedSize()
        .foregroundStyle(ink)
        .padding(.horizontal, compact ? 16 : 24)
        .frame(minWidth: compact ? 0 : 120, maxWidth: wide ? .infinity : nil, minHeight: compact ? 34 : 46)
        .background { background }
        .contentShape(Capsule())
        .scaleEffect(pressed ? 0.97 : 1)
        .opacity(isEnabled || busy ? 1 : 0.5)
        .animation(.spring(duration: 0.2), value: pressed)
    }

    @ViewBuilder private var background: some View {
        switch look {
        case .white:
            Capsule().fill(.white.opacity(pressed ? 0.85 : 1))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
        case .frosted:
            // As faint as a frosted pill, so white words on it read at 4.5:1 or better.
            Capsule().fill(.white.opacity(pressed ? 0.2 : 0.1))
            Capsule().strokeBorder(.white.opacity(0.26))
        case .green: filled(Theme.buttonTop, Theme.buttonBottom)
        case .orange: filled(Theme.orangeButtonTop, Theme.orangeButtonBottom)
        case .red: filled(Theme.redButtonTop, Theme.redButtonBottom)
        }
    }

    private func filled(_ top: Color, _ bottom: Color) -> some View {
        Capsule().fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
            .opacity(pressed ? 0.85 : 1)
            .shadow(color: bottom.opacity(0.3), radius: 6, y: 3)
    }
}

/// A rounded tile with a white symbol on it, in one of HealthyPaws' colours.
struct IconTile: View {
    let symbol: String
    var palette = TilePalette.green
    var size: CGFloat = 34

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        shape
            .fill(LinearGradient(colors: [palette.top, palette.bottom], startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: palette.bottom.opacity(0.35), radius: size * 0.1, y: size * 0.05)
            .accessibilityHidden(true)
    }
}

/// The colours tiles come in. Pictures only: no words are written on them.
struct TilePalette {
    let top: Color
    let bottom: Color

    private init(_ top: UInt32, _ bottom: UInt32) {
        self.top = Color(nsColor: Theme.hex(top))
        self.bottom = Color(nsColor: Theme.hex(bottom))
    }

    static let green = TilePalette(0x95DE70, 0x3B9A39)
    static let teal = TilePalette(0x3AD4AE, 0x0A8F72)
    static let blue = TilePalette(0x62BBF7, 0x1F6FD1)
    static let amber = TilePalette(0xFFC85E, 0xDE8512)
    static let orange = TilePalette(0xFFA463, 0xDB5F16)
    static let coral = TilePalette(0xFF927C, 0xD4473A)
    static let violet = TilePalette(0xB9A0FF, 0x6B4ED6)
    /// For something that's neither good nor bad, such as a scan that was stopped.
    static let slate = TilePalette(0xA9B6C4, 0x5D6B7B)

    private static let all = [green, blue, amber, coral, violet, teal]

    /// The nth colour, so the things in one list each have their own.
    static func at(_ index: Int) -> TilePalette { all[index % all.count] }

    /// How the Mac stands, as a tile's colour: green, amber, orange or coral.
    static func of(_ mood: Health.Mood) -> TilePalette {
        switch mood {
        case .good: green
        case .caution: amber
        case .overdue: orange
        case .alarm: coral
        }
    }
}

/// The pug, or what stands in for it such as the sniffing pup, on a glowing glass disc: the picture a page opens with.
/// `busy` sends sparkles round it.
struct PugDisc<Content: View>: View {
    var size: CGFloat
    var busy: Bool
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Something of the caller's in place of the pug, sized to sit inside the disc.
    init(size: CGFloat = 300, busy: Bool = false, @ViewBuilder content: () -> Content) {
        self.size = size
        self.busy = busy
        self.content = content()
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.glow.opacity(0.32))
                .frame(width: size * 1.05, height: size * 1.05)
                .blur(radius: size * 0.16)
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.3), .white.opacity(0.06)], center: UnitPoint(x: 0.35, y: 0.28),
                                     startRadius: 0, endRadius: size * 0.7))
                .overlay {
                    Circle().strokeBorder(AngularGradient(colors: [.white.opacity(0.8), .white.opacity(0.1), .white.opacity(0.45),
                                                                   .white.opacity(0.05), .white.opacity(0.8)],
                                                          center: .center), lineWidth: 2)
                }
                .overlay {
                    Circle().inset(by: size * 0.07).strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.35), radius: size * 0.08, y: size * 0.05)
            if busy { sparkles }
            content
                .shadow(color: .black.opacity(0.25), radius: 8, y: 6)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var sparkles: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) / 6
            ZStack {
                ForEach(0 ..< 3) { index in
                    Image(systemName: "sparkle")
                        .font(.system(size: size * (index == 0 ? 0.09 : 0.06), weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .offset(y: -size * 0.53)
                        .rotationEffect(.degrees(turn * 360 + Double(index) * 120))
                }
            }
        }
    }
}

extension PugDisc where Content == Pug {
    /// HealthyPaws' pug on the disc.
    init(size: CGFloat = 300, busy: Bool = false) {
        self.init(size: size, busy: busy) { Pug(size: size * 0.8) }
    }
}

/// The HealthyPaws pug.
struct Pug: View {
    var size: CGFloat

    var body: some View {
        Image("Pug")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
