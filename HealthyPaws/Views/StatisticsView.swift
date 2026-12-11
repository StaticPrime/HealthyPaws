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
            VStack(spacing: 12) {
                Picker("Show", selection: $period) {
                    Text("Last 30 days").tag(ScanStatistics.Period.month)
                    Text("Last 12 months").tag(ScanStatistics.Period.year)
                    Text("All time").tag(ScanStatistics.Period.all)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360)
                if statistics.scans == 0 && statistics.found == 0 {
                    ContentUnavailableView("No scans in this time", systemImage: "chart.bar",
                                           description: Text("Run a scan and its numbers show up here."))
                        .padding(.top, 80)
                } else {
                    totals(statistics)
                    StepChart(title: "Files checked", statistics: statistics, colour: Theme.accent, noun: "file",
                              value: \.checked)
                    if statistics.found > 0 {
                        StepChart(title: "Threats found", statistics: statistics, colour: Theme.alarm, noun: "threat",
                                  value: \.threats)
                    }
                    kinds(statistics)
                }
                upcoming
                Text("These come from History: clearing it starts them again.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            .padding(28)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }

    private func totals(_ statistics: ScanStatistics) -> some View {
        HStack(spacing: 12) {
            total("Scans", statistics.scans.formatted(), nil)
            total("Files checked", statistics.checked.formatted(.number.notation(.compactName)), nil)
            total("Threats found", statistics.found.formatted(),
                  statistics.foundByProtection > 0 ? "\(statistics.foundByProtection.formatted()) as files arrived" : nil)
            total("Time scanning", Words.duration(statistics.time), nil)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func total(_ title: String, _ value: String, _ detail: String?) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
                Text(value).font(.title.weight(.semibold))
                if let detail { Text(detail).font(.caption).foregroundStyle(Theme.textSecondary) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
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
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    ForEach(statistics.kinds) { kind in
                        Divider()
                        GridRow {
                            Text(kind.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(kind.scans.formatted())
                            Text(kind.checked.formatted())
                            Text(kind.averageTime.map(Words.duration) ?? "—")
                            Text(kind.threats.formatted())
                                .foregroundStyle(kind.threats > 0 ? Theme.alarm : Theme.textPrimary)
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
                }
                if next.isEmpty {
                    Text("No scan is scheduled.").foregroundStyle(Theme.textSecondary)
                }
                ForEach(Array(next.enumerated()), id: \.offset) { _, scan in
                    HStack {
                        Text(scan.name)
                        Spacer()
                        Text(scan.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }
}

/// One number for each day or month, as bars. The pointer over a bar says what it stands for.
private struct StepChart: View {
    let title: String
    let statistics: ScanStatistics
    let colour: Color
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
                        .font(.caption).monospacedDigit().foregroundStyle(Theme.textSecondary)
                }
                Chart(statistics.steps) { step in
                    BarMark(x: .value(statistics.isDaily ? "Day" : "Month", step.date, unit: unit),
                            y: .value(title, step[keyPath: value]), width: .ratio(0.7))
                        .foregroundStyle(colour)
                        .opacity(chosen == nil || chosen?.date == step.date ? 1 : 0.45)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .accessibilityLabel(step.date.formatted(format))
                        .accessibilityValue(Words.count(step[keyPath: value], noun))
                }
                .chartXSelection(value: $pointed)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                        AxisGridLine().foregroundStyle(Theme.divider)
                        AxisValueLabel()
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: unit, count: max(1, statistics.steps.count / 6))) {
                        AxisValueLabel(format: format)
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
