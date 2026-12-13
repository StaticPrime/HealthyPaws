import SwiftUI

// What the window's pages are drawn with: a deep gradient behind everything, translucent cards on it, paw-print buttons
// for what to do next, and HealthyPaws' pug on a glowing disc.

/// A page's backdrop: a deep gradient, a soft green light where the pictures are, and a darker foot. Its colour is the one
/// chosen in Settings ▸ General ▸ Background color, or with Rotating colors on, the page's own.
struct SceneBackdrop: View {
    let page: AppModel.Page
    @AppStorage(BackdropColor.key) private var chosen = BackdropColor.standard
    @AppStorage(BackdropColor.rotatingKey) private var rotating = false

    /// The page's own colours.
    private var own: [Color] {
        switch page {
        case .home: [Theme.homeTop, Theme.homeBottom]
        case .scan: [Theme.scanTop, Theme.scanBottom]
        case .macHealth: [Theme.macHealthTop, Theme.macHealthBottom]
        case .profiles: [Theme.profilesTop, Theme.profilesBottom]
        case .dogHouse: [Theme.dogHouseTop, Theme.dogHouseBottom]
        case .history: [Theme.historyTop, Theme.historyBottom]
        case .statistics: [Theme.statisticsTop, Theme.statisticsBottom]
        case .definitions: [Theme.definitionsTop, Theme.definitionsBottom]
        }
    }

    var body: some View {
        let colors = rotating ? own : chosen.colors
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Theme.glow.opacity(0.2), .clear], center: UnitPoint(x: 0.34, y: 0.42),
                           startRadius: 0, endRadius: 460)
            LinearGradient(colors: [.clear, .black.opacity(0.22)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// The small title at the top of the window, where macOS would put it.
struct SceneTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.onBackdropSecondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 7)
            .ignoresSafeArea(edges: .top)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A page's own title, big and rounded, at the top of what it shows.
struct PageTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 46, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.onBackdrop)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// A translucent card on a backdrop.
    func backdropCard(radius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Theme.cardFill)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.06)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}

/// A card on a backdrop that things sit on, as wide as there's room for. The whole card takes clicks: some cards are
/// buttons.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        content
            .foregroundStyle(Theme.onBackdrop)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .backdropCard(radius: 20)
            .contentShape(shape)
    }
}

/// A line on a backdrop about something that needs attention, on a darker strip so its colour reads.
struct BackdropNote<Action: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder var action: Action

    init(symbol: String, text: String, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.symbol = symbol
        self.text = text
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.onBackdropCaution).font(.body.weight(.semibold))
            Text(text).foregroundStyle(Theme.onBackdrop).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.24))
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1))
        }
    }
}

/// Buttons on a backdrop: frosted, or white for the thing to do.
struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        PillButton(configuration: configuration, prominent: prominent)
    }
}

private struct PillButton: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(prominent ? Theme.pawInk : Theme.onBackdrop)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background {
                if prominent {
                    shape.fill(.white.opacity(configuration.isPressed ? 0.8 : 1))
                } else {
                    // Faint enough that white words on it read at 4.5:1 or better, even on a card.
                    shape.fill(.white.opacity(configuration.isPressed ? 0.2 : 0.1))
                    shape.strokeBorder(.white.opacity(0.22))
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Buttons side by side, in order, carrying on in a row below when there's no more room. Each keeps its own size.
struct WrappingRow: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.reduce(0) { $0 + $1.size.width } + spacing * CGFloat($0.count - 1) }.max() ?? 0
        let height = rows.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let height = row.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in row {
                subviews[item.index].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading,
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + spacing
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = []
        var x: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if rows.isEmpty || (x > 0 && x + size.width > width) {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }
}

/// A page's icon in the sidebar: its white symbol on frosted glass.
struct SectionIcon: View {
    let page: AppModel.Page
    var selected = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape
            .fill(LinearGradient(colors: [.white.opacity(selected ? 0.45 : 0.28), .white.opacity(selected ? 0.16 : 0.08)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay {
                Image(systemName: page.symbol)
                    .symbolVariant(.fill)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            }
            .frame(width: 34, height: 34)
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            .accessibilityHidden(true)
    }
}

/// A tick box in HealthyPaws' green, for a toggle: `mixed` when only some of what it stands for is ticked.
struct TickBoxStyle: ToggleStyle {
    var mixed = false

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            TickBox(state: mixed ? .some : configuration.isOn ? .on : .off)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

private struct TickBox: View {
    enum Ticked { case off, on, some }

    let state: Ticked
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            if state == .off {
                shape.fill(Theme.surface)
                shape.strokeBorder(Theme.textSecondary.opacity(0.55), lineWidth: 1.5)
            } else {
                shape.fill(Theme.tint)
                Image(systemName: state == .on ? "checkmark" : "minus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 18, height: 18)
        .contentShape(shape)
        .opacity(isEnabled ? 1 : state == .off ? 0.35 : 0.6)
    }
}
