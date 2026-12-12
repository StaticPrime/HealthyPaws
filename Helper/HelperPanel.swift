import HealthyPawsKit
import SwiftUI

/// What opens under the paw: how the Mac stands, with the pug; the scan under way and what's been found; a tile each
/// for automatic protection, the latest scan, Mac Health, the Dog House, the definitions and the scans to come, each
/// opening short details beside the panel (`PanelDetailView`); and the next thing worth doing. Its buttons start, pause
/// and stop scans, and open HealthyPaws at the page that does the rest.
struct HelperPanel: View {
    let model: PanelModel

    static let width: CGFloat = 392

    private var state: PanelState { model.state }
    private var snapshot: HelperSnapshot { state.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let scan = snapshot.scan { ScanCard(scan: scan, model: model) }
                    if !state.threats.isEmpty || state.otherSystems > 0 { FoundCard(model: model) }
                    tiles
                    NextStepCard(model: model)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(maxHeight: model.scrollHeight)
            .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .frame(width: Self.width)
        .background(PanelBackdrop())
        .environment(\.colorScheme, .dark)
        .tint(PanelLook.accent)
    }

    // MARK: Header and foot

    private var header: some View {
        let health = state.health
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Protection")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanelLook.secondary)
                Text(health.headline)
                    .font(PanelLook.figure(27))
                    .foregroundStyle(PanelLook.colour(health.mood))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                Text(Self.line(health, snapshot))
                    .font(.system(size: 12.5))
                    .foregroundStyle(PanelLook.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            PugDisc(size: 70, busy: state.isWorking)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    /// The line under the verdict, as Home has it.
    static func line(_ health: Health, _ snapshot: HelperSnapshot) -> String {
        // Not "nothing needs doing" while files for other systems wait to be decided about.
        if health == .healthy, !snapshot.openFindings.forOtherSystems.isEmpty { return "Your Mac is fine. Good dog." }
        return health.detail
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { model.onOpen("home") } label: {
                HStack(spacing: 7) {
                    Image(systemName: "pawprint.fill").accessibilityHidden(true)
                    Text("Open HealthyPaws")
                }
            }
            .buttonStyle(PanelPillStyle())
            Spacer()
            Button { model.onOpen("settings") } label: { Image(systemName: "gearshape") }
                .buttonStyle(PanelSquareStyle())
                .help("Settings")
                .accessibilityLabel("Settings")
            Menu {
                Button("Check for Updates…") { model.onCheckForUpdates() }
                Button("Settings…") { model.onOpen("settings") }
                Button("About HealthyPaws") { model.onAbout() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PanelLook.text)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.16)))
            .help("More")
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.2))
        .overlay(alignment: .top) { Rectangle().fill(PanelLook.line).frame(height: 1) }
    }

    // MARK: Tiles

    /// Two to a row.
    private var tiles: some View {
        let list = PanelTile.allCases
        return VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { start in
                HStack(spacing: 10) {
                    tile(list[start])
                    if start + 1 < list.count { tile(list[start + 1]) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func tile(_ tile: PanelTile) -> some View {
        let face = Self.face(tile, state)
        return PanelTileButton(symbol: face.symbol, palette: face.palette, title: tile.title, value: face.value,
                               more: face.more, spoken: face.spoken, valueColor: face.color,
                               selected: model.detail == tile) {
            model.toggleDetail(tile)
        }
    }

    /// What a tile shows: its symbol and colour, and how it stands in a few words.
    struct Face {
        var symbol: String
        var palette: TilePalette
        var value: String
        /// A little more, after the value when there's room and under it when there isn't.
        var more: String?
        var color = PanelLook.secondary
        /// What the symbol says, for VoiceOver.
        var spoken: String?
    }

    static func face(_ tile: PanelTile, _ state: PanelState) -> Face {
        let snapshot = state.snapshot
        switch tile {
        case .protection:
            let protection = snapshot.protection ?? ProtectionStatus()
            return protection.isOn
                ? Face(symbol: "shield.lefthalf.filled", palette: .green,
                       value: "On, watching \(Words.count(protection.places.count, "place"))")
                : Face(symbol: "shield.slash.fill", palette: .amber, value: "Off", color: PanelLook.caution)
        case .latestScan:
            guard let scan = state.latestScan else {
                return Face(symbol: "magnifyingglass", palette: .slate, value: Words.ago(nil, now: state.now))
            }
            return Face(symbol: resultSymbol(scan), palette: resultPalette(scan), value: scan.title,
                        more: Words.ago(scan.finishedAt, now: state.now), spoken: result(scan))
        case .macHealth:
            let health = snapshot.macHealth ?? HealthSummary()
            if health.checkedAt == nil {
                return Face(symbol: "stethoscope", palette: .green,
                            value: health.isChecking ? "Taking a first look…" : "Not checked yet")
            }
            return health.warnings > 0
                ? Face(symbol: "stethoscope", palette: .orange, value: "\(Words.count(health.warnings, "thing")) to look at",
                       color: PanelLook.caution)
                : Face(symbol: "stethoscope", palette: .green, value: "Nothing stands out")
        case .dogHouse:
            return Face(symbol: "house.fill", palette: .amber, value: Words.count(snapshot.dogHouseCount, "item"))
        case .definitions:
            let definitions = snapshot.definitions
            return Face(symbol: "books.vertical.fill", palette: .teal, value: definitionsShort(definitions, now: state.now),
                        color: definitions.error != nil && !definitions.isUpdating ? PanelLook.caution : PanelLook.secondary)
        case .scans:
            if let due = state.dueScans.first {
                return Face(symbol: "calendar", palette: .violet, value: "A \(due.title) is due", color: PanelLook.caution)
            }
            guard let next = nextScheduled(snapshot.settings, now: state.now) else {
                return Face(symbol: "calendar", palette: .violet, value: "Not scheduled")
            }
            return Face(symbol: "calendar", palette: .violet, value: "\(next.title) \(relative(next.date, now: state.now))")
        }
    }

    // MARK: What the tiles and details share

    static func resultSymbol(_ scan: ScanRecord) -> String {
        scan.threats > 0 ? "exclamationmark.shield.fill" : scan.outcome == .completed ? "checkmark.shield.fill" : "stop.circle.fill"
    }

    static func resultPalette(_ scan: ScanRecord) -> TilePalette {
        scan.threats > 0 ? .amber : scan.outcome == .completed ? .green : .slate
    }

    /// What a scan found, in a few words.
    static func result(_ scan: ScanRecord) -> String {
        if scan.threats > 0 { return "\(Words.count(scan.threats, "threat")) found" }
        return switch scan.outcome {
        case .completed: "No threats found"
        case .stopped: "Stopped early"
        case .failed: "Didn’t finish"
        }
    }

    /// The definitions in a few words: up to date, or how old.
    static func definitionsShort(_ definitions: DefinitionsStatus, now: Date) -> String {
        if definitions.isUpdating { return "Updating…" }
        guard definitions.isReady else { return "Not downloaded yet" }
        if isUpToDate(definitions, now: now) { return "Up to date" }
        if let updated = definitions.lastUpdated { return "Updated \(Words.ago(updated, now: now).lowercased())" }
        return "Checked \(Words.ago(definitions.lastChecked, now: now).lowercased())"
    }

    /// Checked within the day, and fine.
    static func isUpToDate(_ definitions: DefinitionsStatus, now: Date) -> Bool {
        definitions.isReady && definitions.isFresh(now: now) && definitions.error == nil
    }

    /// The scans HealthyPaws starts by itself: the System Scan, the Deep Scan and the scans someone set up, each with
    /// when it's wanted.
    static func schedules(_ settings: PawsSettings) -> [(title: String, timing: ScanTiming, kind: ScanKind)] {
        [(ScanKind.system.title, settings.systemTiming, .system), (ScanKind.fullSystem.title, settings.deepTiming, .fullSystem)]
            + settings.profiles.filter(\.timing.isOn).map { ($0.name, $0.timing, .profile) }
    }

    /// The next scan HealthyPaws starts by itself, and when.
    static func nextScheduled(_ settings: PawsSettings, now: Date) -> (title: String, date: Date)? {
        schedules(settings).filter(\.timing.isOn)
            .compactMap { schedule in schedule.timing.next(after: now).map { (schedule.title, $0) } }
            .min { $0.1 < $1.1 }
    }

    /// "tomorrow", "in 3 days".
    static func relative(_ date: Date, now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// One of the panel's tiles: its icon, name and how it stands. A click shows its details beside the panel, or hides
/// them again.
struct PanelTileButton: View {
    let symbol: String
    let palette: TilePalette
    let title: String
    let value: String
    var more: String?
    var spoken: String?
    var valueColor = PanelLook.secondary
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                IconTile(symbol: symbol, palette: palette, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PanelLook.text)
                        .lineLimit(1)
                    ViewThatFits(in: .horizontal) {
                        line(more.map { "\(value) · \($0)" } ?? value).lineLimit(1)
                        VStack(alignment: .leading, spacing: 1) {
                            line(value).lineLimit(2)
                            if let more { line(more).lineLimit(1) }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .panelCard(raised: hovering || selected, ring: selected ? PanelLook.bar : nil)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(selected ? "Hide the details" : "Show more about \(title)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, value, more, spoken].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(selected ? "Hides the details" : "Shows the details beside the panel")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(valueColor)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The scan under way: how far it's got, the file it's on, what it has checked and found, and Pause or Resume and Stop.
/// Each line keeps its height, so the panel stays where it is as the scan goes on.
private struct ScanCard: View {
    let scan: ScanProgress
    let model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let fraction = scan.fraction {
                    PanelBar(fraction: fraction)
                } else if scan.pause == nil {
                    ProgressView().progressViewStyle(.linear).tint(PanelLook.bar)
                } else {
                    PanelBar(fraction: 0)
                }
            }
            .frame(height: 6)
            .padding(.bottom, 2)
            .accessibilityLabel(scan.title)
            .accessibilityValue(scan.fraction.map { "\(Int(($0 * 100).rounded())) percent" } ?? "")
            Text(Words.doing(scan))
                .font(.system(size: 12))
                .foregroundStyle(PanelLook.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 8) {
                Text("\(Words.count(scan.checked, "file")) checked · \(Words.count(scan.threats, "threat"))")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(PanelLook.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Button(scan.pause == nil ? "Pause" : "Resume") {
                        scan.pause == nil ? model.onPause() : model.onResume()
                    }
                    Button("Stop") { model.onStop() }
                }
                .buttonStyle(PanelPillStyle())
                .disabled(scan.stopping)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
    }
}

/// What's been found and is waiting: up to three threats by name, and files for other systems, with the way to them.
/// While threats wait it's the first step to take, so it has the paw button.
private struct FoundCard: View {
    let model: PanelModel

    var body: some View {
        let threats = model.state.threats
        let others = model.state.otherSystems
        VStack(alignment: .leading, spacing: 8) {
            ForEach(threats.prefix(3)) { finding in
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(PanelLook.alarm)
                        .accessibilityHidden(true)
                    Text(finding.fileName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PanelLook.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Threat: \(finding.fileName)")
            }
            if threats.count > 3 { PanelNote("and \(threats.count - 3) more") }
            if others > 0 {
                Label(Words.count(others, "file") + " for other systems to look at", systemImage: "info.circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(PanelLook.secondary)
            }
            if threats.isEmpty {
                Button("Review in HealthyPaws") { model.onOpen("results") }
                    .buttonStyle(PanelPillStyle())
                    .padding(.top, 4)
            } else {
                PawButton("Review in HealthyPaws", look: .green, compact: true) { model.onOpen("results") }
                    .padding(.top, 6)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCard()
    }
}

/// The next thing worth doing, one at a time: what it is, and the paw button that does it or opens HealthyPaws where
/// it's done. With more than one, arrows step through them. With nothing to do, it offers a Quick Scan.
struct NextStepCard: View {
    let model: PanelModel
    @State private var index = 0

    var body: some View {
        let state = model.state
        let steps = PanelStep.all(state)
        let shown = steps.isEmpty ? nil : steps[min(index, steps.count - 1)]
        // With nothing else to do, a scan under way or threats waiting have cards of their own that say it all.
        if shown != nil || (state.snapshot.scan == nil && state.threats.isEmpty) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("Next Step")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PanelLook.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if steps.count > 1 { pager(count: steps.count) }
                }
                HStack(alignment: .top, spacing: 14) {
                    IconTile(symbol: shown?.symbol ?? "bolt.fill", palette: shown.map { Self.palette($0.palette) } ?? .green,
                             size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(shown?.title ?? ScanKind.quick.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PanelLook.text)
                            .fixedSize(horizontal: false, vertical: true)
                        // Not said twice when it's what the verdict above says already.
                        if shown?.title != state.health.headline {
                            Text(shown?.text ?? "It checks where malware usually lands.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(PanelLook.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // One green paw at a time: while threats wait, theirs is the one.
                        PawButton(shown?.button ?? "Scan Now", look: state.threats.isEmpty ? .green : .frosted,
                                  compact: true) {
                            if let shown { model.perform(shown.action) } else { model.onScan(.quick) }
                        }
                        .padding(.top, 8)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard()
            }
            .onChange(of: steps.map(\.id)) { index = 0 }
        }
    }

    private func pager(count: Int) -> some View {
        HStack(spacing: 2) {
            Button { index = (index + count - 1) % count } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous")
            Text("\(min(index, count - 1) + 1) of \(count)")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(PanelLook.secondary)
                .frame(minWidth: 40)
            Button { index = (index + 1) % count } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(PanelLook.text)
    }

    static func palette(_ palette: PanelStep.Palette) -> TilePalette {
        switch palette {
        case .amber: .amber
        case .orange: .orange
        case .blue: .blue
        }
    }
}
