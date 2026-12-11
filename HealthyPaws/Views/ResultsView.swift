import AppKit
import HealthyPawsKit
import PuggleLink
import SwiftUI

/// How the last scan went, and what's still waiting from it.
struct ResultsView: View {
    let model: AppModel

    private var findings: [Finding] { model.openFindings }

    /// What the last scan found has all been dealt with, but some of it takes passwords.
    private var stoleSomething: Bool {
        guard let id = model.snapshot?.result?.id else { return false }
        return model.history.findings.contains { $0.scanID == id && $0.state != .allowed && StealerAdvice.applies(to: $0.name) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if findings.isEmpty {
                nothingFound
            } else {
                header.padding(24)
                FindingsList(model: model, done: done)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 18) {
            HealthBadge(health: .threats(findings.count), size: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title.bold())
                account
            }
            Spacer(minLength: 0)
        }
    }

    private var nothingFound: some View {
        VStack(spacing: 12) {
            Pug(size: 160)
            Text(title).font(.title.bold())
            account.multilineTextAlignment(.center)
            if stoleSomething { StealerAdviceView(isOpen: true).frame(maxWidth: 520) }
            Button("Done") { done() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What the scan went through, and why it didn't finish if it didn't.
    @ViewBuilder private var account: some View {
        if let result = model.snapshot?.result {
            Text(summary(result)).foregroundStyle(Theme.textSecondary)
            if let message = result.message {
                Text(message).foregroundStyle(Theme.caution)
            }
        }
    }

    private var title: String {
        if !findings.isEmpty { return Health.threats(findings.count).headline }
        switch model.snapshot?.result?.outcome {
        case .stopped: return "Scan stopped"
        case .failed: return "The scan didn’t finish"
        default:
            // Something was found, and has since been moved or allowed.
            return (model.snapshot?.result?.threats ?? 0) > 0 ? "All dealt with. Good dog!" : "All clear. Good dog!"
        }
    }

    private func summary(_ result: ScanRecord) -> String {
        var parts = ["\(result.title): \(Words.count(result.checked, "file")) checked in \(Words.duration(result.finishedAt.timeIntervalSince(result.startedAt)))"]
        if result.unchanged > 0 { parts.append("\(result.unchanged.formatted()) unchanged since last time") }
        if result.tooLarge > 0 { parts.append("\(result.tooLarge.formatted()) too large to check") }
        if result.unreadable > 0 { parts.append("\(result.unreadable.formatted()) couldn’t be read") }
        return parts.joined(separator: " · ")
    }

    private func done() {
        model.perform(.dismissResults)
        model.page = .home
    }
}

/// What's still waiting, with what to do about it already chosen: Move to Dog House.
struct FindingsList: View {
    let model: AppModel
    /// Closes the results. Nil while a scan is still going.
    var done: (() -> Void)?
    @State private var allowing = false
    @State private var working = false
    /// Ticked by the person: GuardDog is to cut off what's moved.
    @State private var cutsOff = false

    private var findings: [Finding] { model.openFindings }
    private var chosen: [UUID] { findings.map(\.id).filter { !model.leftOut.contains($0) } }

    /// Offered when GuardDog can be asked, and something chosen is a program it could cut off.
    private var canCutOff: Bool {
        model.worksWith(.guardDog) && model.integrations?.guardDogLinked == true
            && findings.contains { !model.leftOut.contains($0.id) && LinkChecks.isProgram($0.appPath ?? $0.path) }
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                // Closed during a scan, where the list has little room.
                if findings.contains(where: { StealerAdvice.applies(to: $0.name) }) {
                    StealerAdviceView(isOpen: done != nil)
                }
                ForEach(findings) { finding in
                    FindingRow(finding: finding, model: model, isChosen: Binding(
                        get: { !model.leftOut.contains(finding.id) },
                        set: { chosen in
                            if chosen { model.leftOut.remove(finding.id) } else { model.leftOut.insert(finding.id) }
                        }))
                }
            }
            .scrollContentBackground(.hidden)
            actions
        }
        .task { await model.loadIntegrations() }
        .confirmationDialog("Always allow \(Words.count(chosen.count, "item"))?", isPresented: $allowing) {
            Button("Always Allow") { act([.alwaysAllow(findings: chosen)]) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("HealthyPaws won’t flag these again, unless they change. Only do this for files you trust.")
        }
    }

    private var actions: some View {
        HStack {
            if let done {
                Button("Done") { done() }
                    .help("Leaves what’s listed where it is.")
            }
            Spacer()
            if working { ProgressView().controlSize(.small) }
            if canCutOff {
                Toggle("Also cut off from the internet", isOn: $cutsOff)
                    .toggleStyle(.checkbox)
                    .help("GuardDog will deny the programs you move every connection.")
            }
            Button("Always Allow…") { allowing = true }
                .disabled(chosen.isEmpty)
            // Return moves them only once the scan is over: the list can appear at any moment while it runs.
            Button("Move to Dog House") {
                // Cut off first: GuardDog knows a program by what's there now.
                act(canCutOff && cutsOff ? [.cutOff(findings: chosen), .moveToDogHouse(findings: chosen)]
                    : [.moveToDogHouse(findings: chosen)])
            }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(done == nil ? nil : .defaultAction)
                .disabled(chosen.isEmpty)
        }
        .controlSize(.large)
        .disabled(working)
        .padding(16)
        .background(.bar)
    }

    private func act(_ commands: [HelperCommand]) {
        working = true
        Task {
            for command in commands { await model.send(command) }
            working = false
        }
    }
}

private struct FindingRow: View {
    let finding: Finding
    let model: AppModel
    @Binding var isChosen: Bool
    /// What GuardDog has seen the program do.
    @State private var network: NetworkSummary?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("Choose \(finding.fileName)", isOn: $isChosen).labelsHidden().toggleStyle(.checkbox)
            Image(systemName: finding.severity == .threat ? "exclamationmark.triangle.fill" : "questionmark.diamond.fill")
                .foregroundStyle(finding.severity == .threat ? Theme.alarm : Theme.caution)
                .font(.title3)
                .accessibilityLabel(finding.severity == .threat ? "Threat" : "Suspicious")
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.fileName).font(.headline)
                Text(Threats.summary(name: finding.name, source: finding.source))
                Text(Words.path(finding.path))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
                Text("\(finding.name) · found by \(finding.source.title)")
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
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More about \(finding.fileName)")
        }
        .padding(.vertical, 6)
        .contextMenu { actions }
        .task(id: model.worksWith(.guardDog) && model.integrations?.guardDogLinked == true) {
            guard model.worksWith(.guardDog), model.integrations?.guardDogLinked == true, LinkChecks.isProgram(finding.appPath ?? finding.path)
            else { return }
            network = await model.networkSummary(finding)
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: finding.path)])
        }
        Button("Look It Up Online") { lookUp() }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(finding.path, forType: .string)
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

    /// Searches the web for the threat's name, and nothing about the file.
    private func lookUp() {
        var search = URLComponents(string: "https://duckduckgo.com/")!
        search.queryItems = [URLQueryItem(name: "q", value: "\(finding.name) malware")]
        if let url = search.url { NSWorkspace.shared.open(url) }
    }
}
