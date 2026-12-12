import HealthyPawsKit
import PawsWire
import SwiftUI

/// A tile's details, beside the panel: a little more about it, and the way to its page in HealthyPaws. Like the panel,
/// it shows only what HealthyPaws Helper knows already.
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
        case .protection: protection
        case .latestScan: latestScan
        case .macHealth: macHealth
        case .dogHouse: dogHouse
        case .definitions: definitions
        case .scans: scans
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

    // MARK: Automatic Protection

    @ViewBuilder private var protection: some View {
        let protection = snapshot.protection ?? ProtectionStatus()
        if protection.isOn {
            summary(.protection, "On", lastChecked(protection))
            let groups = WatchGroup.allCases.compactMap { group in
                let count = protection.places.count { $0.group == group }
                return count > 0 ? (group, count) : nil
            }
            if !groups.isEmpty {
                DetailList(title: "Watching") {
                    ForEach(groups, id: \.0) { group, count in
                        DetailRow(title: group.title,
                                  detail: group == .browsers && !protection.browsers.isEmpty
                                      ? protection.browsers.map(\.name).formatted(.list(type: .and)) : nil,
                                  value: Words.count(count, "place"))
                    }
                }
            }
        } else {
            summary(.protection, "Off", "New files are only checked when you scan.", color: PanelLook.caution)
        }
    }

    private func lastChecked(_ protection: ProtectionStatus) -> String? {
        guard let file = protection.lastChecked, let date = protection.lastCheckedAt else { return nil }
        return "Last checked \((file as NSString).lastPathComponent), \(Words.ago(date, now: state.now).lowercased())"
    }

    // MARK: Latest Scan

    @ViewBuilder private var latestScan: some View {
        if let scan = state.latestScan {
            summary(.latestScan, HelperPanel.result(scan), "\(scan.title) · \(Words.ago(scan.finishedAt, now: state.now))")
        } else {
            summary(.latestScan, "No scans yet", nil)
        }
        if snapshot.scan == nil { scanButtons }
    }

    /// A paw button for the scan wanted now, a Quick Scan when none is, and a pill for each other scan that's due.
    private var scanButtons: some View {
        let due = Health.nextScan(snapshot, now: state.now)?.kind
        var kinds = [due ?? .quick]
        for kind in [ScanKind.quick] + state.dueScans where !kinds.contains(kind) { kinds.append(kind) }
        return HStack(spacing: 8) {
            PawButton(kinds[0].title, look: .green, compact: true) { model.onScan(kinds[0]) }
            ForEach(kinds.dropFirst(), id: \.self) { kind in
                Button(kind.title) { model.onScan(kind) }.buttonStyle(PanelPillStyle())
            }
        }
        .padding(.top, 4)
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

    // MARK: Definitions

    @ViewBuilder private var definitions: some View {
        let definitions = snapshot.definitions
        // When they're up to date, how old they are; when they aren't, when they were last checked for.
        let line: String? = if definitions.isUpdating || !definitions.isReady {
            nil
        } else if HelperPanel.isUpToDate(definitions, now: state.now) {
            definitions.lastUpdated.map { "Updated \(Words.ago($0, now: state.now).lowercased())" }
        } else if definitions.lastUpdated != nil {
            definitions.lastChecked.map { "Checked \(Words.ago($0, now: state.now).lowercased())" }
        } else {
            nil
        }
        summary(.definitions, HelperPanel.definitionsShort(definitions, now: state.now), line,
                color: definitions.error != nil && !definitions.isUpdating ? PanelLook.caution : PanelLook.text)
        if let error = definitions.error, !definitions.isUpdating { PanelNote(error, color: PanelLook.caution) }
        if let mac = definitions.count(of: .mac), mac > 0 {
            let all = SignatureType.allCases.compactMap { definitions.count(of: $0) }.reduce(0, +)
            HStack(spacing: 10) {
                figure(mac, "For the Mac")
                figure(all, "In all")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func figure(_ count: Int, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count.formatted())
                .font(PanelLook.figure(20).monospacedDigit())
                .foregroundStyle(PanelLook.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(name).font(.system(size: 12.5)).foregroundStyle(PanelLook.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard(radius: 14)
        .accessibilityElement(children: .combine)
    }

    // MARK: Scans

    @ViewBuilder private var scans: some View {
        let settings = snapshot.settings
        let face = HelperPanel.face(.scans, state)
        summary(.scans, face.value, nil, color: state.dueScans.isEmpty ? PanelLook.text : PanelLook.caution)
        DetailList(title: nil) {
            ForEach(Array(HelperPanel.schedules(settings).enumerated()), id: \.offset) { _, schedule in
                let due = state.dueScans.contains(schedule.kind)
                DetailRow(title: schedule.title,
                          detail: schedule.timing.isOn ? Words.timing(schedule.timing)
                              : "Wanted \(Words.every(schedule.timing.every)), and not scheduled",
                          value: due ? "Due" : nil, valueColor: PanelLook.caution)
            }
        }
        open("profiles")
    }
}
