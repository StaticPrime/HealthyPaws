import SwiftUI

/// The pages down the window's left side, on a panel of their own with HealthyPaws' name at the top. Scan, Mac Health
/// and Dog House say how many things are waiting there.
struct Sidebar: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // As big as fits the panel.
            Text("HealthyPaws")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.bottom, 16)
                .accessibilityAddTraits(.isHeader)
            ForEach(AppModel.Page.allCases) { item($0) }
            Spacer()
        }
        .padding(.top, 14)
        .padding(.bottom, 12)
        .padding(.horizontal, 10)
        .frame(width: 244, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            shape.fill(.black.opacity(0.2))
            shape.strokeBorder(.white.opacity(0.1))
        }
        // Below the window's own buttons, which stay clear of the panel.
        .padding(8)
    }

    private func item(_ page: AppModel.Page) -> some View {
        let selected = model.page == page
        let count = waiting(page)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { model.page = page } label: {
            HStack(spacing: 11) {
                SectionIcon(page: page, selected: selected)
                Text(page.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.onBackdrop)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let count {
                    Text(count.number.formatted())
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(Theme.onBackdrop)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        // Faint enough that the number reads at 4.5:1 or better on a selected row.
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
            }
            .padding(7)
            .background {
                if selected {
                    shape.fill(.white.opacity(0.14))
                    shape.strokeBorder(.white.opacity(0.14))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(page.title), \(Words.count($0.number, $0.noun))" } ?? page.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// How many things are waiting on a page, as the sidebar has always counted them; nil when there are none.
    private func waiting(_ page: AppModel.Page) -> (number: Int, noun: String)? {
        let count = switch page {
        case .scan: (model.openFindings.threats.count, "threat")
        case .macHealth: (model.snapshot?.macHealth?.warnings ?? 0, "warning")
        case .dogHouse: (model.snapshot?.dogHouseCount ?? 0, "item")
        default: (0, "")
        }
        return count.0 > 0 ? (count.0, count.1) : nil
    }
}
