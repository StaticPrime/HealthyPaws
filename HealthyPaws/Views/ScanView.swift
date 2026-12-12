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

/// The scans to choose from, and the files and folders gathered for one of their own: the pug, Quick Scan and Scan
/// Files, then a card for each of the other scans.
private struct ChooseScanView: View {
    let model: AppModel
    @State private var isTargeted = false

    var body: some View {
        // In the middle, or scrolling when there's more than the window holds.
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    hero
                    if !model.targets.isEmpty {
                        files
                        if !model.openFindings.isEmpty {
                            Text("What was found earlier is still waiting. Clear this list to see it.")
                                .font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                        }
                    }
                    scans
                    if model.targets.isEmpty { dropZone }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 24)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .disabled(model.snapshot == nil)
        .dropDestination(for: URL.self) { urls, _ in
            model.gather(urls)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private var hero: some View {
        HStack(spacing: 36) {
            PugDisc(size: 210)
            VStack(alignment: .leading, spacing: 10) {
                PageTitle("Scan")
                Text("What shall I sniff through?")
                    .font(.title3)
                    .foregroundStyle(Theme.onBackdropSecondary)
                buttons.padding(.top, 12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Quick Scan and Scan Files; once files are gathered, their own Start Scan is the paw button.
    private var buttons: some View {
        WrappingRow(spacing: 12) {
            if model.targets.isEmpty {
                PawButton("Quick Scan") { model.scan(.quick) }
                    .help("Check where malware usually lands")
                Button("Scan Files") { model.chooseFiles() }
                    .buttonStyle(PillButtonStyle())
                    .fixedSize()
                    .help("Choose files and folders to check")
            } else {
                Button("Quick Scan") { model.scan(.quick) }
                    .buttonStyle(PillButtonStyle())
                    .fixedSize()
                    .help("Check where malware usually lands")
            }
        }
    }

    private struct Kind: Identifiable {
        var id: String
        var symbol: String
        var palette: TilePalette
        var title: String
        var subtitle: String
        var action: () -> Void
    }

    /// The System Scan and the Deep Scan, then the person's own.
    private var kinds: [Kind] {
        let wholeMac = model.settings.systemTypes.isEmpty ? "Your whole Mac, for Mac threats" : "Your whole Mac"
        var kinds = [
            Kind(id: "system", symbol: "desktopcomputer", palette: .blue, title: "System Scan", subtitle: wholeMac) {
                model.scan(.system)
            },
            Kind(id: "deep", symbol: "scope", palette: .violet, title: "Deep Scan", subtitle: "The most thorough check") {
                model.scan(.fullSystem)
            },
        ]
        let colours: [TilePalette] = [.teal, .amber, .coral, .green, .orange]
        for (index, profile) in model.settings.profiles.enumerated() {
            kinds.append(Kind(id: profile.id.uuidString, symbol: "pawprint.fill", palette: colours[index % colours.count],
                              title: profile.name, subtitle: when(profile)) { model.scan(profile: profile) })
        }
        return kinds
    }

    /// Two to a row, each as tall as the one beside it.
    private var scans: some View {
        let kinds = kinds
        return Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: kinds.count, by: 2)), id: \.self) { start in
                GridRow {
                    card(kinds[start])
                    if start + 1 < kinds.count {
                        card(kinds[start + 1])
                    } else {
                        Color.clear.gridCellUnsizedAxes(.vertical)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// When it starts by itself, and the next date it will.
    private func when(_ profile: ScanProfile) -> String {
        guard profile.timing.isOn, let next = profile.timing.next(after: Date()) else { return "Not scheduled" }
        return Words.timing(profile.timing) + "\nNext "
            + next.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// A scan to start, the whole card a button.
    private func card(_ kind: Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button(action: kind.action) {
            HStack(spacing: 14) {
                IconTile(symbol: kind.symbol, palette: kind.palette, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title)
                        .font(.headline)
                        .foregroundStyle(Theme.onBackdrop)
                        .lineLimit(2)
                    Text(kind.subtitle)
                        .font(.callout)
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .backdropCard(radius: 20)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }

    /// Where files can be dropped, before any are.
    private var dropZone: some View {
        Text("Drop files and folders here")
            .font(.callout)
            .foregroundStyle(Theme.onBackdropSecondary)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background {
                if isTargeted { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.cardFill) }
            }
            .overlay { dropOutline(radius: 20) }
    }

    /// The files and folders gathered, and Start Scan.
    private var files: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(symbol: "doc.on.doc.fill", palette: .amber, size: 34)
                Text("Files and folders").font(.headline).foregroundStyle(Theme.onBackdrop)
                Spacer()
                Button("Clear") { model.clearTargets() }
                    .buttonStyle(PillButtonStyle())
                Button("Add…") { model.chooseFiles() }
                    .buttonStyle(PillButtonStyle())
            }
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(model.targets, id: \.self) { row($0) }
            }
            .padding(12)
            .overlay { dropOutline(radius: 12) }
            HStack(spacing: 12) {
                TickBoxLine(title: "Check for everything a Deep Scan does", isOn: Bindable(model).deepTargets)
                    .foregroundStyle(Theme.onBackdrop)
                Spacer(minLength: 12)
                PawButton("Start Scan") { model.scanTargets() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .backdropCard(radius: 20)
    }

    private func dropOutline(radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(isTargeted ? Theme.onBackdropAccent : .white.opacity(0.28),
                          style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [6, 4]))
    }

    private func row(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .foregroundStyle(Theme.onBackdrop)
                    .lineLimit(1).truncationMode(.middle)
                Text(Words.path(url.deletingLastPathComponent().path))
                    .font(.caption).foregroundStyle(Theme.onBackdropSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Button { model.remove(target: url) } label: {
                Image(systemName: "xmark.circle.fill").font(.body)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.onBackdropSecondary)
            .accessibilityLabel("Remove \(url.lastPathComponent)")
        }
    }
}

/// A tick box with its words beside it, which tick it too.
struct TickBoxLine: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 8) {
            Toggle(title, isOn: $isOn).toggleStyle(TickBoxStyle())
            Text(title)
                .onTapGesture { isOn.toggle() }
                .accessibilityHidden(true)
        }
    }
}

/// A scan under way: the sniffing pup on its disc, how far the scan is and what it's checking, and Stop. Once
/// something is found, it's listed straight away, with the scan going on above.
private struct LiveScanView: View {
    let model: AppModel
    let scan: ScanProgress

    var body: some View {
        if model.openFindings.isEmpty {
            progress
        } else {
            VStack(spacing: 16) {
                summary
                FindingsList(model: model)
            }
            .padding(.horizontal, 28)
            .padding(.top, 14)
            .padding(.bottom, 20)
        }
    }

    private var progress: some View {
        // In the middle, or scrolling when the window is too short for it all.
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    pup(size: 190)
                        .padding(.bottom, 8)
                    Text(scan.title)
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.onBackdrop)
                        .accessibilityAddTraits(.isHeader)
                    StepTrail(scan: scan)
                    ScanBar(fraction: scan.fraction, paused: scan.pause != nil, secondsLeft: scan.secondsLeft)
                        .frame(maxWidth: 440)
                        .padding(.top, 4)
                    Text(doing)
                        .font(.callout)
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 620)
                    counts
                        .padding(.top, 2)
                    controls(compact: false)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// The pup on its disc, sniffing while the scan runs.
    private func pup(size: CGFloat) -> some View {
        PugDisc(size: size, busy: isSniffing) {
            // As big as the disc holds, the files on the ground clear of its rim.
            SniffingPup(current: scan.current, isSniffing: isSniffing, width: size * 0.8)
                .offset(y: -size * 0.03)
        }
    }

    private var found: String {
        let threats = model.openFindings.threats.count
        return threats > 0 ? Health.threats(threats).headline : "Nothing so far can harm your Mac"
    }

    /// The scan in a few lines, above what it has found so far.
    private var summary: some View {
        HStack(spacing: 24) {
            pup(size: 132)
            VStack(alignment: .leading, spacing: 8) {
                Text(found)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                Text(doing)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ScanBar(fraction: scan.fraction, paused: scan.pause != nil, secondsLeft: scan.secondsLeft, isSmall: true)
                    .frame(maxWidth: 380)
                Text(tally)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.onBackdropSecondary)
                controls(compact: true)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
    }

    private var tally: String {
        var parts = [scan.title, "\(scan.checked.formatted()) checked", Words.duration(scan.elapsed)]
        if let left = scan.secondsLeft, scan.pause == nil { parts.append("about \(Words.duration(max(left, 1))) left") }
        return parts.joined(separator: " · ")
    }

    private var counts: some View {
        HStack(spacing: 36) {
            count("Checked", scan.checked.formatted())
            count("Unchanged", scan.unchanged.formatted())
            count("Threats", scan.threats.formatted(), alarm: scan.threats > 0)
            if let others = scan.otherSystems, others > 0 { count("Other systems", others.formatted()) }
            count("Time", Words.duration(scan.elapsed))
        }
    }

    /// Stop, then Pause or Resume, and Hide.
    private func controls(compact: Bool) -> some View {
        HStack(spacing: 10) {
            PawButton("Stop", symbol: "stop.fill", look: .frosted, compact: compact) { model.perform(.stopScan) }
                .disabled(scan.stopping)
            Button(scan.pause == nil ? "Pause" : "Resume") {
                model.perform(scan.pause == nil ? .pauseScan : .resumeScan)
            }
            .disabled(scan.stopping)
            Button("Hide") { model.page = .home }
                .help("The scan carries on, and the paw in the menu bar shows how far it is.")
        }
        .buttonStyle(PillButtonStyle())
    }

    private var isSniffing: Bool { scan.pause == nil && !scan.stopping }

    private var doing: String {
        let line = Words.doing(scan)
        return line == Words.path(scan.current) ? "Now checking: \(line)" : line
    }

    /// A number and what it counts. The colour that says a threat was found is on a symbol beside it: the number stays
    /// white, to read on the backdrop.
    private func count(_ title: String, _ value: String, alarm: Bool = false) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                if alarm {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.onBackdropAlarm)
                }
                Text(value)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.onBackdrop)
            }
            Text(title).font(.caption).foregroundStyle(Theme.onBackdropSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The steps a scan takes in turn: those done ticked off, the one under way lit up, the rest waiting.
private struct StepTrail: View {
    let scan: ScanProgress

    private var at: Int { scan.steps.firstIndex(of: scan.step) ?? 0 }

    var body: some View {
        // Every step named when there's room, else just the one under way.
        ViewThatFits(in: .horizontal) {
            trail(named: { _ in true })
            trail(named: { $0 == at })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scan.steps.count > 1 ? "\(scan.step.title), \(at + 1) of \(scan.steps.count)" : scan.step.title)
    }

    private func trail(named: @escaping (Int) -> Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(scan.steps.enumerated()), id: \.element) { index, step in
                if index > 0 {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(index <= at ? 0.7 : 0.25))
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? 12 : -12))
                }
                chip(step, index: index, named: named(index))
            }
        }
        .fixedSize()
    }

    private func chip(_ step: ScanStep, index: Int, named: Bool) -> some View {
        let done = index < at
        let current = index == at
        return HStack(spacing: 7) {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                IconTile(symbol: Self.symbol(step), palette: Self.palette(step), size: 20)
                    .opacity(current ? 1 : 0.55)
            }
            if named {
                Text(step.title)
                    .font(.callout.weight(current ? .semibold : .regular))
                    .foregroundStyle(current ? Theme.onBackdrop : Theme.onBackdropSecondary)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, named ? 11 : 6)
        .padding(.vertical, 5)
        // Faint enough that the words read at 4.5:1 or better on the lightest of Scan's backdrop: 4.9:1 on the step
        // under way, 4.6:1 on one done.
        .background {
            if current {
                Capsule().fill(.white.opacity(0.14))
                Capsule().strokeBorder(.white.opacity(0.45))
            } else {
                Capsule().fill(.white.opacity(done ? 0.1 : 0.04))
            }
        }
        .help(step.title)
    }

    static func symbol(_ step: ScanStep) -> String {
        switch step {
        case .definitions: "books.vertical.fill"
        case .startupItems: "power"
        case .runningPrograms: "gearshape.2.fill"
        case .applications: "square.grid.2x2.fill"
        case .browsers: "globe"
        case .files: "doc.fill"
        case .disks: "externaldrive.fill"
        }
    }

    static func palette(_ step: ScanStep) -> TilePalette {
        switch step {
        case .definitions: .teal
        case .startupItems: .amber
        case .runningPrograms: .coral
        case .applications: .blue
        case .browsers: .violet
        case .files: .green
        case .disks: .slate
        }
    }
}

/// How far the scan is: a bar that fills, or a stretch that runs along it while there's nothing to estimate from. Amber
/// while the scan is paused.
private struct ScanBar: View {
    let fraction: Double?
    let paused: Bool
    let secondsLeft: TimeInterval?
    /// Just the bar, without how far and how long, for the line above what's been found.
    var isSmall = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 7) {
            if !isSmall, fraction != nil || (secondsLeft != nil && !paused) {
                HStack {
                    if let fraction {
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.system(.headline, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Theme.onBackdrop)
                    }
                    Spacer(minLength: 12)
                    if let secondsLeft, !paused {
                        Text("About \(Words.duration(max(secondsLeft, 1))) left")
                            .font(.callout)
                            .foregroundStyle(Theme.onBackdropSecondary)
                    }
                }
            }
            bar
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan progress")
        .accessibilityValue(fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "In progress")
    }

    private var fill: AnyShapeStyle {
        paused ? AnyShapeStyle(Theme.onBackdropCaution)
            : AnyShapeStyle(LinearGradient(colors: [Theme.glow, Theme.onBackdropAccent], startPoint: .leading, endPoint: .trailing))
    }

    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                if let fraction {
                    Capsule().fill(fill).frame(width: max(isSmall ? 6 : 8, width * fraction))
                } else {
                    // Thirty times a second is smooth enough, and a good deal lighter than every frame.
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: paused || reduceMotion)) { timeline in
                        let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                        Capsule().fill(fill)
                            .frame(width: width * 0.3)
                            .offset(x: width * 1.3 * phase - width * 0.3)
                    }
                    .clipShape(Capsule())
                }
            }
        }
        .frame(height: isSmall ? 6 : 8)
    }
}
