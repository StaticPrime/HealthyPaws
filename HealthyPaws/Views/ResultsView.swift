import AppKit
import Combine
import HealthyPawsKit
import PuggleLink
import SwiftUI

/// How the last scan went, and what's still waiting from it: the pug and a headline, then what was found on a panel of
/// its own. A scan that left nothing waiting leads with the pug.
struct ResultsView: View {
    let model: AppModel

    private var findings: [Finding] { model.openFindings }

    /// What the last scan found has all been dealt with, but some of it takes passwords.
    private var stoleSomething: Bool {
        guard let id = model.snapshot?.result?.id else { return false }
        return model.history.findings.contains { $0.scanID == id && $0.state != .allowed && StealerAdvice.applies(to: $0.name) }
    }

    var body: some View {
        if findings.isEmpty {
            nothingFound
        } else {
            VStack(alignment: .leading, spacing: 18) {
                header
                FindingsList(model: model, done: done)
            }
            .padding(.horizontal, 28)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
    }

    private var header: some View {
        let threats = findings.threats.count
        let health: Health = threats > 0 ? .threats(threats) : .healthy
        return HStack(spacing: 24) {
            PugDisc(size: 124)
                .overlay(alignment: .bottomTrailing) {
                    IconTile(symbol: health.symbol, palette: .of(health.mood), size: 40)
                        .offset(x: -2, y: -2)
                }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                account
            }
            Spacer(minLength: 0)
        }
    }

    private var nothingFound: some View {
        // In the middle, or scrolling when the advice makes it taller than the window.
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    PugDisc(size: 220)
                        .padding(.bottom, 12)
                    Text(title)
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.onBackdrop)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    account
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 600)
                    if stoleSomething {
                        StealerGuidance(isOpen: true)
                            .frame(maxWidth: 560)
                            .padding(.top, 6)
                    }
                    Button("Done") { done() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                        .padding(.top, 10)
                }
                .padding(36)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// What the scan went through, and why it didn't finish if it didn't.
    @ViewBuilder private var account: some View {
        if let result = model.snapshot?.result {
            Text(summary(result))
                .foregroundStyle(Theme.onBackdropSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = result.message {
                Text(message)
                    .foregroundStyle(Theme.onBackdropCaution)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var title: String {
        if !findings.isEmpty {
            let threats = findings.threats.count
            return threats > 0 ? Health.threats(threats).headline : "Nothing here can harm your Mac"
        }
        switch model.snapshot?.result?.outcome {
        case .stopped: return "Scan stopped"
        case .failed: return "The scan didn’t finish"
        default:
            // Something was found, and has since been moved or allowed.
            let found = (model.snapshot?.result?.threats ?? 0) + (model.snapshot?.result?.otherSystems ?? 0)
            return found > 0 ? "All dealt with. Good dog!" : "All clear. Good dog!"
        }
    }

    private func summary(_ result: ScanRecord) -> String {
        var parts = ["\(result.title): \(Words.count(result.checked, "file")) checked in \(Words.duration(result.finishedAt.timeIntervalSince(result.startedAt)))"]
        if result.unchanged > 0 { parts.append("\(result.unchanged.formatted()) unchanged since last time") }
        if let others = result.otherSystems, others > 0 { parts.append("\(Words.count(others, "find")) for other systems") }
        if result.tooLarge > 0 { parts.append("\(result.tooLarge.formatted()) too large to check") }
        if result.unreadable > 0 { parts.append("\(result.unreadable.formatted()) couldn’t be read") }
        return parts.joined(separator: " · ")
    }

    private func done() {
        model.perform(.dismissResults)
        model.page = .home
    }
}

/// What's still waiting, with what to do about it already chosen: Move to Dog House. On a panel that follows the Mac's
/// light or dark, with the buttons along its foot.
struct FindingsList: View {
    let model: AppModel
    /// Closes the results. Nil while a scan is still going.
    var done: (() -> Void)?
    @State private var allowing = false
    @State private var working = false
    /// Ticked by the person: GuardDog is to cut off what's moved.
    @State private var cutsOff = false
    /// Other systems' finds waiting for a yes: moved when they're inside apps, or all marked safe at once.
    @State private var moving: [Finding]?
    @State private var markingAll = false

    /// What could harm this Mac, and what couldn't: only the first is chosen for moving ahead of time.
    private var findings: [Finding] { model.openFindings.threats }
    private var others: [Finding] { model.openFindings.forOtherSystems }
    private var chosen: [UUID] { findings.map(\.id).filter { !model.leftOut.contains($0) } }

    /// Offered when GuardDog can be asked, and something chosen is a program it could cut off.
    private var canCutOff: Bool {
        model.worksWith(.guardDog) && model.integrations?.guardDogLinked == true
            && findings.contains { !model.leftOut.contains($0.id) && LinkChecks.isProgram($0.appPath ?? $0.path) }
    }

    var body: some View {
        VStack(spacing: 14) {
            // Closed during a scan, where there's little room.
            if findings.contains(where: { StealerAdvice.applies(to: $0.name) }) {
                StealerGuidance(isOpen: done != nil)
            }
            panel
        }
        .task { await model.loadIntegrations() }
        .confirmationDialog("Always allow \(Words.count(chosen.count, "item"))?", isPresented: $allowing) {
            Button("Always Allow") { act([.alwaysAllow(findings: chosen)]) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HealthyPaws won’t flag these again, unless they change. Only do this for files you trust.")
        }
        .confirmationDialog("Mark \(Words.count(others.count, "file")) as safe?", isPresented: $markingAll) {
            Button("Mark All as Safe") { act([.alwaysAllow(findings: others.map(\.id))]) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HealthyPaws won’t flag these again, unless they change. You can undo this in History ▸ Allowed.")
        }
        .confirmationDialog(moveTitle, isPresented: Binding(get: { moving != nil }, set: { if !$0 { moving = nil } }),
                            presenting: moving) { found in
            Button("Move to Dog House", role: .destructive) { act([.moveToDogHouse(findings: found.map(\.id))]) }
            Button("Cancel", role: .cancel) {}
        } message: { found in
            Text(moveWarning(found))
        }
    }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(findings) { finding in
                        FindingRow(finding: finding, model: model, isChosen: Binding(
                            get: { !model.leftOut.contains(finding.id) },
                            set: { chosen in
                                if chosen { model.leftOut.remove(finding.id) } else { model.leftOut.insert(finding.id) }
                            }))
                        if finding.id != findings.last?.id { Divider().padding(.leading, 82) }
                    }
                    if !others.isEmpty { otherSystems }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }
            Divider()
            actions
        }
        .foregroundStyle(Theme.textPrimary)
        .background(Theme.surface)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .modifier(MacLook())
    }

    /// Malware for other systems: nothing is chosen or moved until the person says.
    private var otherSystems: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !findings.isEmpty { Divider() }
            HStack(spacing: 10) {
                Text("Malware for other systems")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if others.count > 1 {
                    Button("Mark All as Safe…") { markingAll = true }
                    Button("Move All…") { moving = others }
                }
            }
            .buttonStyle(PanelPillStyle(compact: true))
            .disabled(working)
            .padding(.top, 16)
            Text(wontHarm)
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, 4)
            ForEach(others) { finding in
                OtherSystemRow(finding: finding, model: model,
                               move: {
                                   if finding.appPath == nil {
                                       act([.moveToDogHouse(findings: [finding.id])])
                                   } else {
                                       moving = [finding]
                                   }
                               },
                               markSafe: { act([.alwaysAllow(findings: [finding.id])]) })
                    .disabled(working)
                if finding.id != others.last?.id { Divider().padding(.leading, 52) }
            }
        }
    }

    private var wontHarm: String {
        let runs = [OtherSystem.windows, .linux].filter { system in others.contains { $0.system == system } }
            .map { $0 == .windows ? "Windows" : "Linux" }
        let unless = runs.isEmpty ? "" : " unless you run \(runs.joined(separator: " or ")) programs on it"
        return "These won’t harm this Mac\(unless), but don’t pass them on. Nothing is moved until you say."
    }

    private var moveTitle: String {
        (moving?.count ?? 0) == 1 ? "Move it to the Dog House?" : "Move \(moving?.count ?? 0) files to the Dog House?"
    }

    /// A file inside an app takes the whole app with it, which may be one that's wanted.
    private func moveWarning(_ found: [Finding]) -> String {
        let apps = Set(found.compactMap(\.appPath).map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension })
            .sorted()
        guard let first = apps.first else { return "You can restore them from the Dog House." }
        let which = apps.count == 1 ? "\(first), and moving it moves the whole app"
            : "apps (\(apps.joined(separator: ", "))), and moving them moves the whole apps"
        let inside = found.count == 1 ? "This file is inside " : "Some are inside "
        return inside + which + ". An app that’s moved won’t open until you restore it."
    }

    /// Along the panel's foot: Done, then what to do about the threats that are ticked, with GuardDog's cut-off above
    /// the paw button when it's offered.
    private var actions: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if canCutOff, !findings.isEmpty {
                TickBoxLine(title: "Also cut off from the internet", isOn: $cutsOff)
                    .help("GuardDog will deny the programs you move every connection.")
                    .padding(.top, 14)
            }
            HStack(spacing: 12) {
                if let done {
                    Button("Done") { done() }
                        .buttonStyle(PanelPillStyle())
                        .help("Leaves what’s listed where it is.")
                }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                if !findings.isEmpty { choices }
            }
            .frame(height: 64)
        }
        .disabled(working)
        .padding(.horizontal, 18)
        .background(Theme.canvas)
    }

    /// What to do about the threats that are ticked.
    @ViewBuilder private var choices: some View {
        Button("Always Allow…") { allowing = true }
            .buttonStyle(PanelPillStyle())
            .disabled(chosen.isEmpty)
        // Return moves them only once the scan is over: the list can appear at any moment while it runs.
        PawButton("Move to Dog House", look: .green) {
            // Cut off first: GuardDog knows a program by what's there now.
            act(canCutOff && cutsOff ? [.cutOff(findings: chosen), .moveToDogHouse(findings: chosen)]
                : [.moveToDogHouse(findings: chosen)])
        }
        .keyboardShortcut(done == nil ? nil : .defaultAction)
        .disabled(chosen.isEmpty)
    }

    private func act(_ commands: [HelperCommand]) {
        working = true
        Task {
            for command in commands { await model.send(command) }
            working = false
        }
    }
}

/// Removing malware that takes passwords doesn't take those back, so this says what does: a card on the backdrop,
/// above what was found.
private struct StealerGuidance: View {
    @State var isOpen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 12) {
                    IconTile(symbol: "key.fill", palette: .orange, size: 30)
                    Text("\(StealerAdvice.title). What to do now")
                        .font(.headline)
                        .foregroundStyle(Theme.onBackdrop)
                    Spacer(minLength: 0)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.onBackdropSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(StealerAdvice.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).").monospacedDigit()
                            Text(step)
                        }
                    }
                }
                .foregroundStyle(Theme.onBackdrop)
                .padding(.leading, 42)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .backdropCard(radius: 18)
    }
}

/// The Mac's own light or dark, for the panel the findings are listed on: the window's backdrops are always dark.
private struct MacLook: ViewModifier {
    @State private var scheme = Self.scheme(NSApp.effectiveAppearance)

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, scheme)
            .onReceive(NSApp.publisher(for: \.effectiveAppearance)) { scheme = Self.scheme($0) }
    }

    private static func scheme(_ appearance: NSAppearance) -> ColorScheme {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}

/// A button on the findings' panel beside the paw button: a capsule in the panel's own light or dark, whose words read
/// at 8:1 or better, pressed or not.
private struct PanelPillStyle: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        PanelPill(configuration: configuration, compact: compact)
    }
}

private struct PanelPill: View {
    let configuration: ButtonStyleConfiguration
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(compact ? .callout.weight(.medium) : .body.weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, compact ? 12 : 18)
            .padding(.vertical, compact ? 5 : 9)
            .background {
                Capsule().fill(Theme.textPrimary.opacity(configuration.isPressed ? 0.14 : 0.06))
                Capsule().strokeBorder(Theme.divider)
            }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// The "…" beside a find, with what can be done with the file besides deciding about it.
private struct MoreMenu: View {
    let finding: Finding

    var body: some View {
        Menu {
            FileActions(finding: finding)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(Theme.accentText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More about \(finding.fileName)")
    }
}

/// A file holding malware for another system: which system, what it is, and the two things that can be done.
private struct OtherSystemRow: View {
    let finding: Finding
    let model: AppModel
    let move: () -> Void
    let markSafe: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let system = finding.system { SystemBadge(system: system, size: 38) }
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.fileName).font(.headline)
                Text(Threats.summary(name: finding.name, source: finding.source))
                Text(Words.path(finding.path))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
                Text("\(finding.name) · found by \(finding.source.title)"
                     + (finding.credit.map { ", rule by \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                if let app = finding.appPath {
                    Label("Inside \((app as NSString).lastPathComponent)", systemImage: "app")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 8) {
                    Button("Mark as Safe", action: markSafe)
                    Button("Move to Dog House", action: move)
                }
                .buttonStyle(PanelPillStyle(compact: true))
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
            MoreMenu(finding: finding)
        }
        .padding(.vertical, 12)
        .contextMenu { FileActions(finding: finding) }
    }
}

/// What can be done with a flagged file besides deciding about it.
private struct FileActions: View {
    let finding: Finding

    var body: some View {
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: finding.path)])
        }
        Button("Look It Up Online") { lookUp() }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(finding.path, forType: .string)
        }
    }

    /// Searches the web for the threat's name, and nothing about the file.
    private func lookUp() {
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: "\(finding.name) malware")]
        if let url = search.url { NSWorkspace.shared.open(url) }
    }
}

/// A threat, ticked to be moved, with what it is, where it is and where it came from.
private struct FindingRow: View {
    let finding: Finding
    let model: AppModel
    @Binding var isChosen: Bool
    /// What GuardDog has seen the program do.
    @State private var network: NetworkSummary?

    private var isThreat: Bool { finding.severity == .threat }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Toggle("Choose \(finding.fileName)", isOn: $isChosen)
                .toggleStyle(TickBoxStyle())
                .padding(.top, 9)
            HStack {
                IconTile(symbol: isThreat ? "exclamationmark.triangle.fill" : "questionmark.diamond.fill",
                         palette: isThreat ? .coral : .amber, size: 36)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isThreat ? "Threat" : "Suspicious")
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.fileName).font(.headline)
                Text(Threats.summary(name: finding.name, source: finding.source))
                Text(Words.path(finding.path))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
                Text("\(finding.name) · found by \(finding.source.title)"
                     + (finding.credit.map { ", rule by \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                if let origin {
                    Label(origin, systemImage: "arrow.down.circle").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                ForEach(finding.evidence ?? [], id: \.self) { sentence in
                    Label(sentence, systemImage: "network").font(.caption).foregroundStyle(Theme.caution)
                }
                if let connections {
                    Label(connections, systemImage: "dog").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if let app = finding.appPath {
                    Label("The whole of \((app as NSString).lastPathComponent) will be moved.", systemImage: "app")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            MoreMenu(finding: finding)
        }
        .padding(.vertical, 12)
        .contextMenu { FileActions(finding: finding) }
        .task(id: model.worksWith(.guardDog) && model.integrations?.guardDogLinked == true) {
            guard model.worksWith(.guardDog), model.integrations?.guardDogLinked == true, LinkChecks.isProgram(finding.appPath ?? finding.path)
            else { return }
            network = await model.networkSummary(finding)
        }
    }

    private var origin: String? {
        let app = finding.downloadedBy
        let site = finding.downloadedFrom.map { URL(string: $0)?.host() ?? $0 }
        switch (app, site) {
        case let (app?, site?): return "Downloaded by \(app) from \(site)"
        case let (app?, nil): return "Downloaded by \(app)"
        case let (nil, site?): return "Downloaded from \(site)"
        default: return nil
        }
    }

    /// What GuardDog has seen the program do, in a line.
    private var connections: String? {
        guard let network else { return nil }
        var parts: [String] = []
        if let first = network.firstSeen { parts.append("first seen \(first.formatted(.relative(presentation: .named)))") }
        parts.append(network.destinations.isEmpty ? "no connections seen"
            : "reached \(Words.count(network.destinations.count, "place"))")
        let blocked = network.destinations.filter(\.isBlocklisted).map(\.host)
        if let first = blocked.first { parts.append("\(blocked.count) on a blocklist (\(first))") }
        return "GuardDog: " + parts.joined(separator: ", ")
    }
}
