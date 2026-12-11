import HealthyPawsKit
import PawsWire
import SwiftUI

/// One line on how the Mac stands, the button that puts it right, and what's been happening.
struct HomeView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let snapshot = model.snapshot {
                    hero(Health.of(snapshot), snapshot)
                    let others = snapshot.openFindings.forOtherSystems
                    if !others.isEmpty { otherSystemsCard(others) }
                    if let protection = snapshot.protection { protectionCard(protection, snapshot) }
                    if let health = snapshot.macHealth { healthCard(health) }
                    if let scan = model.history.scans.first { latestCard(scan) }
                    facts(snapshot)
                } else {
                    ProgressView("Waking HealthyPaws Helper…")
                        .padding(.top, 120)
                }
            }
            .padding(28)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.gather(urls)
            return true
        }
    }

    private func hero(_ health: Health, _ snapshot: HelperSnapshot) -> some View {
        Card {
            HStack(spacing: 22) {
                Pug(size: 130)
                    .overlay(alignment: .bottomTrailing) {
                        HealthBadge(health: health, size: 40)
                            .background(Circle().fill(Theme.surface))
                    }
                VStack(alignment: .leading, spacing: 8) {
                    Text(health.headline)
                        .font(.title.bold())
                        .foregroundStyle(health.mood == .good ? Theme.textPrimary : Theme.colour(health.mood))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail(health, snapshot))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 8) { actions(health, snapshot) }
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func detail(_ health: Health, _ snapshot: HelperSnapshot) -> String {
        if health == .needsDefinitions, let error = snapshot.definitions.error { return error }
        // Not "nothing needs doing" while files for other systems wait to be decided about.
        if health == .healthy, !snapshot.openFindings.forOtherSystems.isEmpty { return "Your Mac is fine. Good dog." }
        return health.detail
    }

    /// What puts it right: first the state's own button, then an update and the scan that's due.
    @ViewBuilder private func actions(_ health: Health, _ snapshot: HelperSnapshot) -> some View {
        switch health {
        case .threats:
            button("See What Was Found", prominent: true) { model.page = .scan }
        case .scanning:
            button("Show the Scan", prominent: true) { model.page = .scan }
        case .needsDefinitions:
            if snapshot.definitions.isUpdating {
                working
            } else {
                button("Try Again") { model.perform(.updateDefinitions) }
            }
        case .needsFullDiskAccess:
            button("Give Full Disk Access…", prominent: true) { model.showsFullDiskAccess = true }
        case .updatingDefinitions:
            working
        case .oldDefinitions:
            UpToDateReader(model: model) { upToDate in
                if !upToDate {
                    button("Update Now", prominent: true) { model.updateNow() }
                        .disabled(model.isUpdatingNow)
                }
            }
        case .protectionOff:
            button("Turn On", prominent: true) { model.settings.protectsAutomatically = true }
        case .appUpdate, .scanDue, .healthy:
            EmptyView()
        }
        if let version = snapshot.updateAvailable {
            button("Update HealthyPaws to \(version)", prominent: isAppUpdate(health)) { model.updater.install() }
        }
        switch health {
        case .threats, .scanning, .needsDefinitions, .needsFullDiskAccess:
            EmptyView()
        default:
            if let scan = Health.nextScan(snapshot) {
                button("Run \(scan.kind.title)", prominent: isScanDue(health)) { model.scan(scan.kind) }
            }
        }
    }

    private var working: some View {
        ProgressView().progressViewStyle(.linear).frame(maxWidth: 260)
            .accessibilityLabel("Updating the virus definitions")
    }

    private func isAppUpdate(_ health: Health) -> Bool {
        if case .appUpdate = health { true } else { false }
    }

    private func isScanDue(_ health: Health) -> Bool {
        if case .scanDue = health { true } else { false }
    }

    @ViewBuilder private func button(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        if prominent {
            Button(title, action: action).buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            Button(title, action: action).controlSize(.large)
        }
    }

    private func protectionCard(_ protection: ProtectionStatus, _ snapshot: HelperSnapshot) -> some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: protection.isOn ? "shield.lefthalf.filled" : "shield.slash")
                    .font(.title)
                    .foregroundStyle(protection.isOn ? Theme.accent : Theme.caution)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Automatic Protection").font(.caption).foregroundStyle(Theme.textSecondary)
                    Text(protection.isOn ? "On" : "Off").font(.title3.weight(.semibold))
                    Text(detail(protection)).font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                // When there's nothing else to say, the button at the top is this one already.
                if !snapshot.settings.protectsAutomatically, Health.of(snapshot) != .protectionOff {
                    button("Turn On") { model.settings.protectsAutomatically = true }
                }
            }
        }
    }

    private func detail(_ protection: ProtectionStatus) -> String {
        guard protection.isOn else { return "New files are only checked when you scan." }
        var parts = ["Watching \(Words.count(protection.places.count, "place"))"]
        if !protection.browsers.isEmpty {
            parts[0] += " and \(protection.browsers.map(\.name).formatted(.list(type: .and)))"
        }
        if let file = protection.lastChecked, let date = protection.lastCheckedAt {
            parts.append("Last checked \((file as NSString).lastPathComponent), \(Words.ago(date).lowercased())")
        }
        return parts.joined(separator: " · ")
    }

    /// Other systems' malware waiting to be decided about, said quietly: it can't harm this Mac.
    private func otherSystemsCard(_ others: [Finding]) -> some View {
        Button { model.page = .scan } label: {
            Card {
                HStack(spacing: 14) {
                    ForEach(OtherSystem.allCases.filter { system in others.contains { $0.system == system } }, id: \.self) {
                        SystemBadge(system: $0)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Malware for other systems").font(.caption).foregroundStyle(Theme.textSecondary)
                        Text(others.count == 1 ? "1 file to decide about" : "\(others.count.formatted()) files to decide about")
                            .font(.title3.weight(.semibold))
                        Text(others.count == 1 ? "It won’t harm this Mac. Mark it as safe or move it to the Dog House."
                             : "They won’t harm this Mac. Mark them as safe or move them to the Dog House.")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func healthCard(_ health: HealthSummary) -> some View {
        Button { model.page = .macHealth } label: {
            Card {
                HStack(spacing: 14) {
                    Image(systemName: "stethoscope")
                        .font(.title)
                        .foregroundStyle(health.tint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mac Health").font(.caption).foregroundStyle(Theme.textSecondary)
                        Text(health.headline).font(.title3.weight(.semibold))
                        Text(health.detail).font(.caption).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// What the last scan went through and found, with a way to it.
    private func latestCard(_ scan: ScanRecord) -> some View {
        let waiting = model.snapshot?.result != nil || !model.openFindings.isEmpty
        return Button { model.page = waiting ? .scan : .history } label: {
            Card {
                HStack(spacing: 14) {
                    Image(systemName: scan.threats > 0 ? "exclamationmark.shield"
                          : scan.outcome == .completed ? "checkmark.shield" : "stop.circle")
                        .font(.title)
                        .foregroundStyle(scan.threats > 0 ? Theme.caution
                                         : scan.outcome == .completed ? Theme.accent : Theme.textSecondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Latest Scan").font(.caption).foregroundStyle(Theme.textSecondary)
                        Text("\(scan.title) · \(Words.ago(scan.finishedAt))").font(.title3.weight(.semibold))
                        Text(account(scan)).font(.caption).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func account(_ scan: ScanRecord) -> String {
        var parts: [String] = []
        if scan.outcome == .stopped { parts.append("Stopped early") }
        if scan.outcome == .failed { parts.append("Didn’t finish") }
        parts.append("\(Words.count(scan.checked, "file")) checked")
        if scan.unchanged > 0 { parts.append("\(scan.unchanged.formatted()) unchanged since last time") }
        parts.append(scan.threats > 0 ? "\(Words.count(scan.threats, "threat")) found" : "No threats found")
        if let others = scan.otherSystems, others > 0 { parts.append("\(others.formatted()) for other systems") }
        return parts.joined(separator: " · ")
    }

    private func facts(_ snapshot: HelperSnapshot) -> some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Button { model.page = .profiles } label: {
                    fact("Last System Scan", Words.ago(snapshot.lastSystemScan), wanted(snapshot.settings.systemTiming))
                }
                .buttonStyle(.plain)
                Button { model.page = .profiles } label: {
                    fact("Last Deep Scan", Words.ago(snapshot.lastFullScan), wanted(snapshot.settings.deepTiming))
                }
                .buttonStyle(.plain)
            }
            GridRow {
                Button { model.page = .definitions } label: {
                    UpToDateReader(model: model) { upToDate in
                        fact("Virus definitions", definitionsTitle(snapshot.definitions, upToDate: upToDate),
                             definitionsDetail(snapshot.definitions))
                    }
                }
                .buttonStyle(.plain)
                Button { model.page = .dogHouse } label: {
                    fact("Dog House", Words.count(snapshot.dogHouseCount, "item"),
                         "Flagged files wait here, where they can do no harm")
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func wanted(_ timing: ScanTiming) -> String {
        timing.isOn ? Words.timing(timing) : "Wanted \(Words.every(timing.every)), and not scheduled"
    }

    private func fact(_ title: String, _ value: String, _ detail: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
                Text(value).font(.title3.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func definitionsTitle(_ definitions: DefinitionsStatus, upToDate: Bool) -> String {
        if definitions.isUpdating { return "Updating…" }
        guard definitions.isReady else { return "Not downloaded yet" }
        if upToDate, definitions.error == nil { return "Everything is up to date" }
        return "Checked \(Words.ago(definitions.lastChecked).lowercased())"
    }

    private func definitionsDetail(_ definitions: DefinitionsStatus) -> String {
        if let error = definitions.error { return error }
        let mac = definitions.counts[SignatureType.mac.rawValue] ?? 0
        guard mac > 0 else { return "Updated by themselves, at least once a day" }
        return "\(mac.formatted()) for the Mac, and Apple’s \(definitions.appleRules.formatted()) rules"
    }
}
