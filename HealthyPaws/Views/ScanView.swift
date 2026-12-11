import HealthyPawsKit
import SwiftUI

/// The scan going on, or what the last one found, or the choice of what to scan.
struct ScanView: View {
    let model: AppModel

    var body: some View {
        if let scan = model.snapshot?.scan {
            LiveScanView(model: model, scan: scan)
        } else if model.snapshot?.result != nil || (model.targets.isEmpty && !model.openFindings.isEmpty) {
            ResultsView(model: model)
        } else {
            ChooseScanView(model: model)
        }
    }
}

/// The scans to choose from, and the files and folders gathered for one of their own.
private struct ChooseScanView: View {
    let model: AppModel
    @State private var isTargeted = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Pug(size: 110)
                Text("What shall I sniff through?").font(.title2.bold())
                scans
                files
                if !model.openFindings.isEmpty {
                    Text("What was found earlier is still waiting. Clear this list to see it.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .disabled(model.snapshot == nil)
        .dropDestination(for: URL.self) { urls, _ in
            model.gather(urls)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private var wholeMac: String {
        model.settings.systemTypes.isEmpty ? "Your whole Mac, for Mac threats" : "Your whole Mac"
    }

    /// The three scans, then the person's own, three to a row.
    private var scans: some View {
        let own = model.settings.profiles
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                tile("Quick Scan", "Where malware usually lands") { symbol("bolt") } action: { model.scan(.quick) }
                tile("System Scan", wholeMac) { symbol("desktopcomputer") } action: { model.scan(.system) }
                tile("Deep Scan", "The most thorough check") { symbol("scope") } action: { model.scan(.fullSystem) }
            }
            ForEach(Array(stride(from: 0, to: own.count, by: 3)), id: \.self) { first in
                GridRow {
                    ForEach(own[first..<min(first + 3, own.count)]) { profile in
                        tile(profile.name, when(profile)) { Pug(size: 36) } action: { model.scan(profile: profile) }
                    }
                }
            }
        }
    }

    /// When it starts by itself, and the next date it will.
    private func when(_ profile: ScanProfile) -> String {
        guard profile.timing.isOn, let next = profile.timing.next(after: Date()) else { return "Not scheduled" }
        return Words.timing(profile.timing) + "\nNext "
            + next.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.title2).foregroundStyle(Theme.accent)
    }

    private func tile(_ title: String, _ subtitle: String, @ViewBuilder icon: () -> some View,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    icon().frame(height: 30)
                    Text(title).font(.headline).lineLimit(2)
                    Text(subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .buttonStyle(.plain)
    }

    private var files: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Files and folders").font(.headline)
                    Spacer()
                    if !model.targets.isEmpty {
                        Button("Clear") { model.clearTargets() }
                    }
                    Button("Add…") { model.chooseFiles() }
                }
                if model.targets.isEmpty {
                    Text("Drop files and folders here")
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 90)
                        .overlay { dropOutline }
                } else {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(model.targets, id: \.self) { row($0) }
                    }
                    .padding(8)
                    .overlay { dropOutline }
                    HStack {
                        Toggle("Check for everything a Deep Scan does",
                               isOn: Bindable(model).deepTargets)
                        Spacer()
                        Button("Start Scan") { model.scanTargets() }
                            .glassButton(prominent: true)
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }

    private var dropOutline: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(isTargeted ? Theme.accent : Theme.divider,
                          style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [6, 4]))
    }

    private func row(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(Words.path(url.deletingLastPathComponent().path))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Button { model.remove(target: url) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityLabel("Remove \(url.lastPathComponent)")
        }
    }
}

private struct LiveScanView: View {
    let model: AppModel
    let scan: ScanProgress

    var body: some View {
        if model.openFindings.isEmpty {
            progress
        } else {
            // Something has been found: it's listed straight away, with the scan going on above.
            VStack(spacing: 0) {
                summary.padding(20)
                Divider()
                FindingsList(model: model)
            }
        }
    }

    private var progress: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack(spacing: 24) {
                    SniffingPup(current: scan.current, isSniffing: isSniffing)
                    ScanRing(fraction: scan.fraction, paused: scan.pause != nil, secondsLeft: scan.secondsLeft)
                }
                Text(scan.title)
                    .font(.title2.bold())
                Text(doing)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 620)
                HStack(spacing: 36) {
                    count("Checked", scan.checked.formatted())
                    count("Unchanged", scan.unchanged.formatted())
                    count("Threats", scan.threats.formatted(), colour: scan.threats > 0 ? Theme.alarm : Theme.textPrimary)
                    if let others = scan.otherSystems, others > 0 { count("Other systems", others.formatted()) }
                    count("Time", Words.duration(scan.elapsed))
                }
                steps
                controls
                    .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }

    private var found: String {
        let threats = model.openFindings.threats.count
        return threats > 0 ? Health.threats(threats).headline : "Nothing so far can harm your Mac"
    }

    /// The scan in a few lines, above what it has found so far.
    private var summary: some View {
        HStack(spacing: 16) {
            SniffingPup(current: scan.current, isSniffing: isSniffing, width: 112)
            ScanRing(fraction: scan.fraction, paused: scan.pause != nil, secondsLeft: scan.secondsLeft, isSmall: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(found).font(.title3.bold())
                Text(doing)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(tally).font(.caption).monospacedDigit().foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            controls
        }
    }

    private var tally: String {
        var parts = [scan.title, "\(scan.checked.formatted()) checked", Words.duration(scan.elapsed)]
        if let left = scan.secondsLeft, scan.pause == nil { parts.append("about \(Words.duration(max(left, 1))) left") }
        return parts.joined(separator: " · ")
    }

    private var controls: some View {
        HStack {
            Button(scan.pause == nil ? "Pause" : "Resume") {
                model.perform(scan.pause == nil ? .pauseScan : .resumeScan)
            }
            .disabled(scan.stopping)
            Button("Stop") { model.perform(.stopScan) }
                .disabled(scan.stopping)
            Button("Hide") { model.page = .home }
                .help("The scan carries on, and the paw in the menu bar shows how far it is.")
        }
        .glassButton()
    }

    private var isSniffing: Bool { scan.pause == nil && !scan.stopping }

    private var doing: String {
        let line = Words.doing(scan)
        return line == Words.path(scan.current) ? "Now checking: \(line)" : line
    }

    private func count(_ title: String, _ value: String, colour: Color = Theme.textPrimary) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(colour)
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var steps: some View {
        let current = scan.steps.firstIndex(of: scan.step) ?? 0
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(scan.steps.enumerated()), id: \.element) { index, step in
                    HStack(spacing: 10) {
                        Image(systemName: index < current ? "checkmark.circle.fill"
                              : index == current ? "circle.inset.filled" : "circle")
                            .foregroundStyle(index <= current ? Theme.accent : Theme.textSecondary)
                        Text(step.title)
                            .fontWeight(index == current ? .semibold : .regular)
                            .foregroundStyle(index <= current ? Theme.textPrimary : Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(index < current ? "Done" : index == current ? "In progress" : "Waiting")
                }
            }
        }
        .frame(maxWidth: 300)
    }
}

/// How far the scan is: a ring that fills, or goes round while there's nothing to estimate from.
private struct ScanRing: View {
    let fraction: Double?
    let paused: Bool
    let secondsLeft: TimeInterval?
    var isSmall = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var thickness: CGFloat { isSmall ? 7 : 12 }

    var body: some View {
        ZStack {
            Circle().stroke(Theme.divider, lineWidth: thickness)
            if let fraction {
                arc(0, max(0.004, fraction), turned: 0)
            } else {
                // Thirty times a second is smooth enough, and a good deal lighter than every frame.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: paused || reduceMotion)) { timeline in
                    arc(0, 0.25, turned: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) * 180)
                }
            }
            VStack(spacing: 2) {
                if let fraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: isSmall ? 17 : 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if let secondsLeft, !paused, !isSmall {
                        Text("About \(Words.duration(max(secondsLeft, 1))) left")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Image(systemName: "pawprint.fill").font(.system(size: isSmall ? 22 : 40)).foregroundStyle(Theme.accent)
                }
            }
        }
        .frame(width: isSmall ? 70 : 170, height: isSmall ? 70 : 170)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan progress")
        .accessibilityValue(fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "In progress")
    }

    private func arc(_ from: Double, _ to: Double, turned: Double) -> some View {
        Circle()
            .trim(from: from, to: to)
            .stroke(paused ? Theme.caution : Theme.accent, style: StrokeStyle(lineWidth: thickness, lineCap: .round))
            .rotationEffect(.degrees(turned - 90))
    }
}
