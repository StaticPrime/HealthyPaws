import Charts
import HealthyPawsKit
import SwiftUI

/// What the scans in History add up to.
struct StatisticsView: View {
    let model: AppModel
    @State private var period = ScanStatistics.Period.month

    var body: some View {
        let statistics = ScanStatistics(scans: model.history.scans, findings: model.history.findings, period: period)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    PageTitle("Statistics")
                    Spacer(minLength: 20)
                    PeriodPicker(period: $period)
                }
                if statistics.scans == 0 && statistics.found == 0 {
                    VStack(spacing: 8) {
                        Image(systemName: "chart.bar").font(.system(size: 30)).foregroundStyle(Theme.onBackdropSecondary)
                        Text("No scans in this time").font(.headline).foregroundStyle(Theme.onBackdrop)
                        Text("Run a scan and its numbers show up here.").foregroundStyle(Theme.onBackdropSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                    .backdropCard()
                } else {
                    totals(statistics)
                    StepChart(title: "Files checked", statistics: statistics, colours: [ChartLook.mint, ChartLook.teal],
                              noun: "file", value: \.checked)
                    if statistics.found > 0 {
                        StepChart(title: "Threats found", statistics: statistics, colours: [Theme.onBackdropAlarm],
                                  noun: "threat", value: \.threats)
                    }
                    kinds(statistics)
                }
                upcoming
                Text("These come from History: clearing it starts them again.")
                    .font(.caption)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 36)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
    }

    private func totals(_ statistics: ScanStatistics) -> some View {
        HStack(spacing: 14) {
            total("Scans", statistics.scans.formatted(), "magnifyingglass", .blue, nil)
            total("Files checked", statistics.checked.formatted(.number.notation(.compactName)), "doc.on.doc.fill", .teal,
                  nil)
            total("Threats found", statistics.found.formatted(),
                  statistics.found > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill",
                  statistics.found > 0 ? .coral : .green,
                  statistics.foundByProtection > 0 ? "\(statistics.foundByProtection.formatted()) as files arrived" : nil)
            total("Time scanning", Words.duration(statistics.time), "clock.fill", .violet, nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One of the numbers across the top: its tile, the number, and what it counts.
    private func total(_ title: String, _ value: String, _ symbol: String, _ palette: TilePalette,
                       _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            IconTile(symbol: symbol, palette: palette, size: 30)
                .padding(.bottom, 8)
            Text(value)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.onBackdrop)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title).font(.callout).foregroundStyle(Theme.onBackdropSecondary)
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.onBackdropSecondary) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .backdropCard(radius: 20)
        .accessibilityElement(children: .combine)
    }

    private func kinds(_ statistics: ScanStatistics) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("By scan").font(.headline)
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                    GridRow {
                        Text("Scan").gridColumnAlignment(.leading)
                        Text("Runs")
                        Text("Files checked")
                        Text("Usually takes")
                        Text("Threats")
                        Text("Last run")
                    }
                    .font(.caption).foregroundStyle(Theme.onBackdropSecondary)
                    ForEach(statistics.kinds) { kind in
                        Divider()
                        GridRow {
                            Text(kind.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(kind.scans.formatted())
                            Text(kind.checked.formatted())
                            Text(kind.averageTime.map(Words.duration) ?? "—")
                            HStack(spacing: 5) {
                                if kind.threats > 0 {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Theme.onBackdropAlarm)
                                        .accessibilityHidden(true)
                                }
                                Text(kind.threats.formatted())
                            }
                            Text(Words.ago(kind.last))
                        }
                        .monospacedDigit()
                    }
                }
            }
        }
    }

    /// What's due to start by itself.
    private var upcoming: some View {
        let settings = model.settings
        let scheduled = [(ScanKind.system.title, settings.systemTiming), (ScanKind.fullSystem.title, settings.deepTiming)]
            + settings.profiles.map { ($0.name, $0.timing) }
        let next = scheduled.compactMap { name, timing in
            timing.isOn ? timing.next(after: Date()).map { (name: name, date: $0) } : nil
        }
        .sorted { $0.date < $1.date }
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Coming up").font(.headline)
                    Spacer()
                    Button("Profiles…") { model.page = .profiles }
                        .buttonStyle(PillButtonStyle())
                }
                if next.isEmpty {
                    Text("No scan is scheduled.").foregroundStyle(Theme.onBackdropSecondary)
                }
                ForEach(Array(next.enumerated()), id: \.offset) { _, scan in
                    HStack {
                        Text(scan.name)
                        Spacer()
                        Text(scan.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                            .foregroundStyle(Theme.onBackdropSecondary)
                    }
                }
            }
        }
    }
}

/// The charts' colours, as the menu bar panel's: pictures only, each 3:1 or better on a card anywhere on Statistics'
/// backdrop (teal 3.3:1, mint 5.4:1), with the alarm colour (3.7:1) for threats alone, on a faint grid.
private enum ChartLook {
    static let teal = Color(nsColor: Theme.hex(0x2FC9A3))
    static let mint = Color(nsColor: Theme.hex(0xB3F0E0))
    static let grid = Color.white.opacity(0.1)
}

/// The time the numbers cover: frosted segments on the backdrop, with the chosen one in white.
private struct PeriodPicker: View {
    @Binding var period: ScanStatistics.Period
    @Namespace private var chosen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let periods: [(period: ScanStatistics.Period, title: String)] = [
        (.month, "Last 30 days"), (.year, "Last 12 months"), (.all, "All time"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.periods, id: \.period) { choice in
                let selected = period == choice.period
                Button { period = choice.period } label: {
                    Text(choice.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(selected ? Theme.pawInk : Theme.onBackdrop)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background {
                            if selected { Capsule().fill(.white).matchedGeometryEffect(id: "chosen", in: chosen) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background {
            // As faint as a frosted pill, so white words on it read at 4.5:1 or better.
            Capsule().fill(.white.opacity(0.1))
            Capsule().strokeBorder(.white.opacity(0.22))
        }
        .fixedSize()
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: period)
        .accessibilityRepresentation {
            Picker("Show", selection: $period) {
                ForEach(Self.periods, id: \.period) { Text($0.title).tag($0.period) }
            }
            .pickerStyle(.segmented)
        }
    }
}

/// One number for each day or month, as bars. The pointer over a bar says what it stands for.
private struct StepChart: View {
    let title: String
    let statistics: ScanStatistics
    /// The bars' colours, top to bottom.
    let colours: [Color]
    let noun: String
    let value: KeyPath<ScanStatistics.Step, Int>
    @State private var pointed: Date?

    private var unit: Calendar.Component { statistics.isDaily ? .day : .month }

    var body: some View {
        let chosen = pointed.flatMap { date in
            statistics.steps.first { Calendar.current.isDate($0.date, equalTo: date, toGranularity: unit) }
        }
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    // Where the pointer is, said in words above the bars so it never covers them.
                    Text(chosen.map(says) ?? (statistics.isDaily ? "Each day" : "Each month"))
                        .font(.caption).monospacedDigit().foregroundStyle(Theme.onBackdropSecondary)
                }
                Chart(statistics.steps) { step in
                    BarMark(x: .value(statistics.isDaily ? "Day" : "Month", step.date, unit: unit),
                            y: .value(title, step[keyPath: value]), width: .ratio(0.7))
                        .foregroundStyle(LinearGradient(colors: colours, startPoint: .top, endPoint: .bottom))
                        .opacity(chosen == nil || chosen?.date == step.date ? 1 : 0.45)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .accessibilityLabel(step.date.formatted(format))
                        .accessibilityValue(Words.count(step[keyPath: value], noun))
                }
                .chartXSelection(value: $pointed)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                        AxisGridLine().foregroundStyle(ChartLook.grid)
                        AxisValueLabel().foregroundStyle(Theme.onBackdropSecondary)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: unit, count: max(1, statistics.steps.count / 6))) {
                        AxisValueLabel(format: format).foregroundStyle(Theme.onBackdropSecondary)
                    }
                }
                .frame(height: 140)
            }
        }
    }

    private var format: Date.FormatStyle {
        statistics.isDaily ? .dateTime.day().month(.abbreviated) : .dateTime.month(.abbreviated).year(.twoDigits)
    }

    private func says(_ step: ScanStatistics.Step) -> String {
        "\(step.date.formatted(format)): \(Words.count(step[keyPath: value], noun))"
    }
}
