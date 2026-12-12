import HealthyPawsKit
import SwiftUI

/// Every scan and everything found, and what's been allowed.
struct HistoryView: View {
    private enum Part: String, CaseIterable {
        case scans = "Scans", found = "Found", allowed = "Allowed"
    }

    let model: AppModel
    @State private var part = Part.scans
    @State private var clearing = false
    @State private var allowedSelection: Set<Int64> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                PageTitle("History")
                Spacer(minLength: 20)
                Group {
                    if part == .allowed {
                        Button("Stop Allowing") { stopAllowing(allowedSelection) }.disabled(allowedSelection.isEmpty)
                    } else {
                        Button("Clear History…") { clearing = true }
                            .disabled(model.history.scans.isEmpty && model.history.findings.isEmpty)
                    }
                }
                .buttonStyle(PillButtonStyle())
            }
            ListPanel {
                VStack(spacing: 0) {
                    Picker("Show", selection: $part) {
                        ForEach(Part.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)
                    .padding(12)
                    Divider()
                    switch part {
                    case .scans: scans
                    case .found: found
                    case .allowed: allowed
                    }
                }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 22)
        .padding(.bottom, 24)
        .confirmationDialog("Clear History?", isPresented: $clearing) {
            Button("Clear History", role: .destructive) { model.perform(.clearHistory) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The Dog House and what you’ve allowed stay as they are.")
        }
    }

    private var scans: some View {
        Table(model.history.scans) {
            TableColumn("Date") { Text($0.startedAt, format: .dateTime.day().month().hour().minute()) }
                .width(min: 150, ideal: 160)
            TableColumn("Scan") { Text($0.title) }
                .width(min: 90, ideal: 120)
            TableColumn("Result") { scan in
                Text(result(scan)).foregroundStyle(scan.threats > 0 ? Theme.alarm : Theme.textPrimary)
                    .help(scan.message ?? "")
            }
            .width(min: 90, ideal: 130)
            TableColumn("Files checked") { Text($0.checked.formatted()) }
                .width(min: 80, ideal: 100)
            TableColumn("Took") { Text(Words.duration($0.finishedAt.timeIntervalSince($0.startedAt))) }
                .width(min: 50, ideal: 70)
        }
        .overlay { if model.history.scans.isEmpty { empty("No scans yet", "magnifyingglass") } }
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
    }

    private var found: some View {
        Table(model.history.findings) {
            TableColumn("Date") { Text($0.date, format: .dateTime.day().month().hour().minute()) }
                .width(min: 150, ideal: 160)
            TableColumn("File") { Text($0.fileName).help(Words.path($0.path)) }
                .width(min: 90, ideal: 140)
            TableColumn("Threat", value: \.name)
                .width(min: 100, ideal: 170)
            TableColumn("What happened") { Text(happened($0)) }
        }
        .overlay { if model.history.findings.isEmpty { empty("Nothing has been found", "checkmark.circle") } }
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
    }

    private var allowed: some View {
        Table(model.history.allowed, selection: $allowedSelection) {
            TableColumn("File") { Text(($0.path as NSString).lastPathComponent) }
            TableColumn("Allowed as", value: \.name)
            TableColumn("Where") { Text(Words.path($0.path)).truncationMode(.middle).help(Words.path($0.path)) }
            TableColumn("Since") { Text($0.date, format: .dateTime.day().month().year()) }
        }
        .contextMenu(forSelectionType: Int64.self) { ids in
            if !ids.isEmpty { Button("Stop Allowing") { stopAllowing(ids) } }
        }
        .overlay { if model.history.allowed.isEmpty { empty("Nothing is always allowed", "hand.raised") } }
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
    }

    private func empty(_ title: String, _ symbol: String) -> some View {
        ContentUnavailableView(title, systemImage: symbol)
    }

    private func stopAllowing(_ ids: Set<Int64>) {
        model.perform(.removeAllowed(ids: Array(ids)))
        allowedSelection = []
    }

    private func result(_ scan: ScanRecord) -> String {
        switch scan.outcome {
        case .completed: scan.threats > 0 ? Words.count(scan.threats, "threat")
            : (scan.otherSystems ?? 0) > 0 ? "\(Words.count(scan.otherSystems ?? 0, "find")) for other systems" : "All clear"
        case .stopped: "Stopped"
        case .failed: "Didn’t finish"
        }
    }

    private func happened(_ finding: Finding) -> String {
        switch finding.state {
        case .open: "Nothing yet"
        case .quarantined: finding.automatic == true ? "Moved to the Dog House automatically" : "In the Dog House"
        case .allowed: finding.system == nil ? "Always allowed" : "Marked as safe"
        case .restored: "Restored"
        case .deleted: "Deleted"
        case .gone: "Removed by something else"
        }
    }
}
