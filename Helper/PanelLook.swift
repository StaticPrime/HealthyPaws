import HealthyPawsKit
import SwiftUI

/// The menu bar panel's look: a deep green backdrop, the same in light and dark as the window's pages are, with
/// translucent cards on it and HealthyPaws' green in its bars.
///
/// Contrast, worked out on the backdrop's lightest part with a card (white at 0.08) over it: white words read at 8.8:1,
/// the softer white at 5.7:1, the green for words at 6.1:1, amber at 6.3:1, orange at 5.5:1 and coral at 4.8:1. On a
/// tile that's selected or under the pointer (white at 0.14) they read at 7.4, 4.9, 5.1, 5.3, 4.6 and 4.0:1, so no
/// words on a tile are coral: there it's for symbols only. On the backdrop itself, where the verdict is, coral reads at
/// 6.1:1, and still at 4.0:1 in the middle of the glow, which sits behind the pug, away from small words. The bar's
/// green reads at 3.4:1 on its track on a card.
enum PanelLook {
    static let top = Color(nsColor: Theme.hex(0x1A4418))
    static let bottom = Color(nsColor: Theme.hex(0x071607))

    static let text = Color.white
    static let secondary = Color.white.opacity(0.74)
    /// HealthyPaws' green, for words.
    static let accent = Color(nsColor: Theme.hex(0x9BEB82))
    static let caution = Color(nsColor: Theme.hex(0xFFD48A))
    /// A scan well past due: between caution and alarm.
    static let overdue = Color(nsColor: Theme.hex(0xFFBE8C))
    /// What needs doing something about. Symbols, and the verdict; never words on a tile.
    static let alarm = Color(nsColor: Theme.hex(0xFFA99E))

    static let card = Color.white.opacity(0.08)
    static let cardRaised = Color.white.opacity(0.14)
    static let line = Color.white.opacity(0.1)
    /// A bar's fill, HealthyPaws' green, on its track: pictures only.
    static let bar = Color(nsColor: Theme.hex(0x6FD655))
    static let track = Color.white.opacity(0.13)

    /// Big figures and titles, rounded as the window's are.
    static func figure(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// How the Mac stands, as the colour of words on the backdrop.
    static func colour(_ mood: Health.Mood) -> Color {
        switch mood {
        case .good: accent
        case .caution: caution
        case .overdue: overdue
        case .alarm: alarm
        }
    }
}

/// The panel's backdrop: the gradient, and a soft light where the pug sits.
struct PanelBackdrop: View {
    /// Where the light is, or nil for none.
    var glow: UnitPoint? = UnitPoint(x: 0.86, y: 0.06)

    var body: some View {
        ZStack {
            LinearGradient(colors: [PanelLook.top, PanelLook.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let glow {
                RadialGradient(colors: [Theme.glow.opacity(0.2), .clear], center: glow, startRadius: 0, endRadius: 120)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// A translucent card on the panel's backdrop; `raised` for a tile under the pointer or selected, `ring` to outline
    /// the selected one.
    func panelCard(radius: CGFloat = 16, raised: Bool = false, ring: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(raised ? PanelLook.cardRaised : PanelLook.card)
            if let ring {
                shape.strokeBorder(ring, lineWidth: 2)
            } else {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
    }
}

/// A thin bar, filled to `fraction` on its track: how far a scan has got.
struct PanelBar: View {
    let fraction: Double
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(PanelLook.track)
                .overlay(alignment: .leading) {
                    Capsule().fill(PanelLook.bar)
                        .frame(width: geometry.size.width * CGFloat(min(max(fraction, 0), 1)))
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A plain button on the backdrop: white words, frosted behind.
struct PanelPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PanelPill(configuration: configuration)
    }
}

private struct PanelPill: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(PanelLook.text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.24 : 0.14)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22)))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
    }
}

/// A square button with a symbol, along the panel's foot and at the top of the details.
struct PanelSquareStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(PanelLook.text)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.white.opacity(configuration.isPressed ? 0.24 : 0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.16)))
            .contentShape(Rectangle())
    }
}

/// Words on the panel, in the softer white.
struct PanelNote: View {
    let text: String
    var color = PanelLook.secondary

    init(_ text: String, color: Color = PanelLook.secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A titled list on a card, in the details: the places watched, the schedule, the Dog House's newest.
struct DetailList<Rows: View>: View {
    let title: String?
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(PanelLook.text)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 2) { rows }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard(radius: 14)
        }
    }
}

/// One row of a `DetailList`: a name, with how it stands on the right and, below, a line more.
struct DetailRow: View {
    let title: String
    var detail: String?
    var value: String?
    var valueColor = PanelLook.secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PanelLook.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(PanelLook.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if let value {
                Text(value)
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
