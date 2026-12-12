import HealthyPawsKit
import SwiftUI

/// The details of the Latest Scan, Mac Health or the Dog House, beside the panel: a little more about it, and the scans
/// that are due or the way to its page in HealthyPaws. Like the panel, it shows only what HealthyPaws Helper knows
/// already.
struct PanelDetailView: View {
    let model: PanelModel

    static let width: CGFloat = 340

    private var state: PanelState { model.state }
    private var snapshot: HelperSnapshot { state.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let tile = model.detail {
                HStack(alignment: .center) {
                    Text(tile.title)
                        .font(PanelLook.figure(22))
                        .foregroundStyle(PanelLook.text)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button { model.detail = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(PanelSquareStyle())
                        .help("Hide the details")
                        .accessibilityLabel("Hide the details")
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { content(tile) }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 18)
                }
                .frame(maxHeight: model.scrollHeight + 60)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: Self.width)
        .background(PanelBackdrop(glow: nil))
        .environment(\.colorScheme, .dark)
        .tint(PanelLook.accent)
    }

    @ViewBuilder private func content(_ tile: PanelTile) -> some View {
        switch tile {
        case .latestScan: latestScan
        case .macHealth: macHealth
        case .dogHouse: dogHouse
        case .protection, .definitions: EmptyView()
        }
    }

    /// Its tile's symbol, then how it stands in big type, with a line under it.
    private func summary(_ tile: PanelTile, _ title: String, _ line: String?, color: Color = PanelLook.text) -> some View {
        let face = HelperPanel.face(tile, state)
        return HStack(alignment: .center, spacing: 14) {
            IconTile(symbol: face.symbol, palette: face.palette, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(PanelLook.figure(19, .semibold))
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
                if let line { PanelNote(line) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// The way to the page that does more, in HealthyPaws.
    private func open(_ page: String) -> some View {
        Button("Open in HealthyPaws") { model.onOpen(page) }
            .buttonStyle(PanelPillStyle())
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: Latest Scan

    @ViewBuilder private var latestScan: some View {
        if let scan = state.latestScan {
            summary(.latestScan, HelperPanel.result(scan), "\(scan.title) · \(Words.ago(scan.finishedAt, now: state.now))")
        } else {
            summary(.latestScan, "No scans yet", nil)
        }
        if snapshot.scan == nil { dueScans }
    }

    /// A paw button for each scan that's due, two at most and all the same size, Quick before System before Deep; or
    /// word that none is.
    @ViewBuilder private var dueScans: some View {
        let due = Array(state.dueKinds.prefix(2))
        if due.isEmpty {
            Text("No Scans Due")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(PanelLook.secondary)
                .padding(.top, 2)
        } else {
            HStack(spacing: 8) {
                ForEach(due, id: \.self) { kind in
                    PawButton(kind.title, look: Self.look(kind), compact: true, wide: true) { model.onScan(kind) }
                }
                // One alone is as wide as it would be beside another.
                if due.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            }
            .padding(.top, 4)
        }
    }

    /// Quick green, System orange, Deep red.
    private static func look(_ kind: ScanKind) -> PawButton.Look {
        switch kind {
        case .system: .orange
        case .fullSystem: .red
        default: .green
        }
    }

    // MARK: Mac Health

    @ViewBuilder private var macHealth: some View {
        let health = snapshot.macHealth ?? HealthSummary()
        let face = HelperPanel.face(.macHealth, state)
        summary(.macHealth, face.value, checked(health), color: health.warnings > 0 ? PanelLook.caution : PanelLook.text)
        if let groups = state.healthGroups {
            DetailList(title: nil) {
                group("Startup Items", groups.startup)
                group("App Trust", groups.apps)
                group("Privacy", groups.privacy)
            }
        }
        open("mac-health")
    }

    private func checked(_ health: HealthSummary) -> String? {
        guard let date = health.checkedAt else { return nil }
        return health.isChecking ? "Checking now…" : "Checked \(Words.ago(date, now: state.now).lowercased())"
    }

    private func group(_ title: String, _ count: Int) -> some View {
        DetailRow(title: title, value: count > 0 ? "\(count.formatted()) to look at" : "Nothing stands out",
                  valueColor: count > 0 ? PanelLook.caution : PanelLook.secondary)
    }

    // MARK: Dog House

    @ViewBuilder private var dogHouse: some View {
        let count = snapshot.dogHouseCount
        if count == 0 {
            summary(.dogHouse, "The Dog House is empty", nil)
        } else {
            summary(.dogHouse, Words.count(count, "item"), nil)
            if !state.newestInDogHouse.isEmpty {
                DetailList(title: "Newest") {
                    ForEach(state.newestInDogHouse) { item in
                        DetailRow(title: item.fileName, value: Words.ago(item.date, now: state.now))
                    }
                }
            }
        }
        open("dog-house")
    }
}
