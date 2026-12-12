import HealthyPawsKit
import PawsWire
import SwiftUI

/// How the Mac stands, with the pug, the one thing to do next and the scans to start, then what's been happening.
struct HomeView: View {
    let model: AppModel

    var body: some View {
        Group {
            if let snapshot = model.snapshot {
                ScrollView {
                    // Asks again each minute whether the definitions are up to date, for Update Now and what's said of them.
                    UpToDateReader(model: model) { upToDate in
                        VStack(alignment: .leading, spacing: 30) {
                            hero(Health.of(snapshot), snapshot, upToDate: upToDate)
                            cards(snapshot, upToDate: upToDate)
                        }
                    }
                    .padding(.horizontal, 36)
                    .padding(.top, 22)
                    .padding(.bottom, 30)
                    .frame(maxWidth: 940)
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large)
                    Text("Waking HealthyPaws Helper…").font(.title3).foregroundStyle(Theme.onBackdropSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.gather(urls)
            return true
        }
    }

    // MARK: How the Mac stands

    private func hero(_ health: Health, _ snapshot: HelperSnapshot, upToDate: Bool) -> some View {
        HStack(spacing: 36) {
            PugDisc(size: 200, busy: isScanning(health))
                .overlay(alignment: .bottomTrailing) {
                    IconTile(symbol: health.symbol, palette: .of(health.mood), size: 50)
                        .offset(x: -4, y: -4)
                }
            VStack(alignment: .leading, spacing: 10) {
                Text(health.headline)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(detail(health, snapshot))
                    .font(.title3)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if isWorking(health, snapshot) {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(Theme.onBackdropAccent)
                        .frame(maxWidth: 260)
                        .padding(.top, 4)
                        .accessibilityLabel("Updating the virus definitions")
                }
                buttons(steps(health, snapshot, upToDate: upToDate))
                    .padding(.top, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    private func detail(_ health: Health, _ snapshot: HelperSnapshot) -> String {
        if health == .needsDefinitions, let error = snapshot.definitions.error { return error }
        // Not "nothing needs doing" while files for other systems wait to be decided about.
        if health == .healthy, !snapshot.openFindings.forOtherSystems.isEmpty { return "Your Mac is fine. Good dog." }
        return health.detail
    }

    /// A button in the hero: the first is the paw button, the rest are frosted.
    private struct Step {
        var id: String
        var title: String
        var help = ""
        var disabled = false
        var action: () -> Void
    }

    /// What puts it right: first the state's own button, then an update and the scan that's due, then Quick Scan and
    /// Scan Files, which are here whenever a scan isn't running.
    private func steps(_ health: Health, _ snapshot: HelperSnapshot, upToDate: Bool) -> [Step] {
        var steps: [Step] = []
        switch health {
        case .threats:
            steps.append(Step(id: "found", title: "See What Was Found") { model.page = .scan })
        case .scanning:
            steps.append(Step(id: "scan", title: "Show the Scan") { model.page = .scan })
        case .needsDefinitions where !snapshot.definitions.isUpdating:
            steps.append(Step(id: "retry", title: "Try Again") { model.perform(.updateDefinitions) })
        case .needsFullDiskAccess:
            steps.append(Step(id: "access", title: "Give Full Disk Access…") { model.showsFullDiskAccess = true })
        case .oldDefinitions where !upToDate:
            steps.append(Step(id: "update-now", title: "Update Now", disabled: model.isUpdatingNow) { model.updateNow() })
        case .protectionOff:
            steps.append(Step(id: "turn-on", title: "Turn On") { model.settings.protectsAutomatically = true })
        default:
            break
        }
        if let version = snapshot.updateAvailable {
            steps.append(Step(id: "app-update", title: "Update HealthyPaws to \(version)") { model.updater.install() })
        }
        switch health {
        case .threats, .scanning, .needsDefinitions, .needsFullDiskAccess:
            break
        default:
            if let scan = Health.nextScan(snapshot) {
                steps.append(Step(id: "scan-\(scan.kind.rawValue)", title: "Run \(scan.kind.title)") { model.scan(scan.kind) })
            }
        }
        if isScanning(health) { return steps }
        // A Quick Scan that's due is asked for already.
        if !steps.contains(where: { $0.id == "scan-\(ScanKind.quick.rawValue)" }) {
            steps.append(Step(id: "quick", title: "Quick Scan", help: "Check where malware usually lands") {
                model.scan(.quick)
            })
        }
        steps.append(Step(id: "files", title: "Scan Files", help: "Choose files and folders to check") {
            model.chooseFiles()
        })
        return steps
    }

    /// The paw button, then the rest beside it, carrying on below when there's no more room.
    private func buttons(_ steps: [Step]) -> some View {
        WrappingRow(spacing: 12) {
            if let first = steps.first { paw(first) }
            ForEach(steps.dropFirst(), id: \.id) { pill($0) }
        }
    }

    private func paw(_ step: Step) -> some View {
        PawButton(step.title, action: step.action)
            .disabled(step.disabled)
            .help(step.help)
    }

    private func pill(_ step: Step) -> some View {
        Button(step.title, action: step.action)
            .buttonStyle(PillButtonStyle())
            .fixedSize()
            .disabled(step.disabled)
            .help(step.help)
    }

    private func isScanning(_ health: Health) -> Bool {
        if case .scanning = health { true } else { false }
    }

    /// While the definitions are being fetched, which a bar shows.
    private func isWorking(_ health: Health, _ snapshot: HelperSnapshot) -> Bool {
        switch health {
        case .needsDefinitions: snapshot.definitions.isUpdating
        case .updatingDefinitions: true
        default: false
        }
    }

    // MARK: What's been happening

    private struct Fact {
        var symbol: String
        var palette: TilePalette
        var title: String
        var value: String
        var detail: String
        /// The page the card opens, when it's a button.
        var opens: AppModel.Page?
        var button: (title: String, action: () -> Void)?
    }

    /// Two to a row, each as tall as the one beside it; one left over has the row to itself.
    private func cards(_ snapshot: HelperSnapshot, upToDate: Bool) -> some View {
        let facts = facts(snapshot, upToDate: upToDate)
        let others = snapshot.openFindings.forOtherSystems
        return Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            if !others.isEmpty {
                GridRow { otherSystemsCard(others).gridCellColumns(2) }
            }
            ForEach(Array(stride(from: 0, to: facts.count, by: 2)), id: \.self) { start in
                GridRow {
                    if start + 1 < facts.count {
                        card(facts[start])
                        card(facts[start + 1])
                    } else {
                        card(facts[start]).gridCellColumns(2)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func facts(_ snapshot: HelperSnapshot, upToDate: Bool) -> [Fact] {
        var facts: [Fact] = []
        if let protection = snapshot.protection {
            var fact = Fact(symbol: protection.isOn ? "shield.lefthalf.filled" : "shield.slash.fill",
                            palette: protection.isOn ? .green : .amber, title: "Automatic Protection",
                            value: protection.isOn ? "On" : "Off", detail: detail(protection))
            // When there's nothing else to say, the button at the top is this one already.
            if !snapshot.settings.protectsAutomatically, Health.of(snapshot) != .protectionOff {
                fact.button = ("Turn On", { model.settings.protectsAutomatically = true })
            }
            facts.append(fact)
        }
        if let health = snapshot.macHealth {
            facts.append(Fact(symbol: "stethoscope", palette: health.warnings > 0 ? .orange : .green,
                              title: "Mac Health", value: health.headline, detail: health.detail, opens: .macHealth))
        }
        if let scan = model.history.scans.first {
            let waiting = snapshot.result != nil || !model.openFindings.isEmpty
            facts.append(Fact(symbol: scan.threats > 0 ? "exclamationmark.shield.fill"
                                  : scan.outcome == .completed ? "checkmark.shield.fill" : "stop.circle.fill",
                              palette: scan.threats > 0 ? .amber : scan.outcome == .completed ? .green : .slate,
                              title: "Latest Scan", value: "\(scan.title) · \(Words.ago(scan.finishedAt))",
                              detail: account(scan), opens: waiting ? .scan : .history))
        }
        facts.append(Fact(symbol: "books.vertical.fill", palette: .teal, title: "Virus definitions",
                          value: definitionsTitle(snapshot.definitions, upToDate: upToDate),
                          detail: definitionsDetail(snapshot.definitions), opens: .definitions))
        facts.append(Fact(symbol: "desktopcomputer", palette: .blue, title: "Last System Scan",
                          value: Words.ago(snapshot.lastSystemScan), detail: wanted(snapshot.settings.systemTiming),
                          opens: .profiles))
        facts.append(Fact(symbol: "scope", palette: .violet, title: "Last Deep Scan",
                          value: Words.ago(snapshot.lastFullScan), detail: wanted(snapshot.settings.deepTiming),
                          opens: .profiles))
        facts.append(Fact(symbol: "house.fill", palette: .amber, title: "Dog House",
                          value: Words.count(snapshot.dogHouseCount, "item"),
                          detail: "Flagged files wait here, where they can do no harm", opens: .dogHouse))
        return facts
    }

    @ViewBuilder private func card(_ fact: Fact) -> some View {
        let content = CardContent(title: fact.title, value: fact.value, detail: fact.detail, opens: fact.opens != nil,
                                  button: fact.button) {
            IconTile(symbol: fact.symbol, palette: fact.palette, size: 40)
        }
        if let page = fact.opens {
            Button { model.page = page } label: { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    /// Other systems' malware waiting to be decided about, said quietly: it can't harm this Mac.
    private func otherSystemsCard(_ others: [Finding]) -> some View {
        Button { model.page = .scan } label: {
            CardContent(title: "Malware for other systems",
                        value: others.count == 1 ? "1 file to decide about" : "\(others.count.formatted()) files to decide about",
                        detail: others.count == 1 ? "It won’t harm this Mac. Mark it as safe or move it to the Dog House."
                            : "They won’t harm this Mac. Mark them as safe or move them to the Dog House.",
                        opens: true, button: nil) {
                HStack(spacing: 8) {
                    ForEach(OtherSystem.allCases.filter { system in others.contains { $0.system == system } }, id: \.self) {
                        SystemBadge(system: $0)
                    }
                }
                .frame(minHeight: 40)
            }
        }
        .buttonStyle(.plain)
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

    private func wanted(_ timing: ScanTiming) -> String {
        timing.isOn ? Words.timing(timing) : "Wanted \(Words.every(timing.every)), and not scheduled"
    }

    private func definitionsTitle(_ definitions: DefinitionsStatus, upToDate: Bool) -> String {
        if definitions.isUpdating { return "Updating…" }
        guard definitions.isReady else { return "Not downloaded yet" }
        if upToDate, definitions.error == nil { return "Everything is up to date" }
        return "Checked \(Words.ago(definitions.lastChecked).lowercased())"
    }

    private func definitionsDetail(_ definitions: DefinitionsStatus) -> String {
        if let error = definitions.error { return error }
        guard let mac = definitions.count(of: .mac), mac > 0 else { return "Updated by themselves, at least once a day" }
        return "\(mac.formatted()) definitions for the Mac"
    }
}

/// One of Home's cards: its tile, what it's about, how that stands and a line more, with a way to its page or a button.
private struct CardContent<Icon: View>: View {
    let title: String
    let value: String
    let detail: String
    /// Whether the card opens a page, which a chevron shows.
    let opens: Bool
    let button: (title: String, action: () -> Void)?
    @ViewBuilder var icon: Icon

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Theme.onBackdrop)
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let button {
                    Button(button.title, action: button.action)
                        .buttonStyle(PillButtonStyle())
                        .padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .backdropCard(radius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: button == nil ? .combine : .contain)
    }
}
