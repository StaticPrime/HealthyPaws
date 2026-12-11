import HealthyPawsKit
import SwiftUI

/// What opens under the paw: how the Mac stands, the scans worth running now, and what's been found lately.
struct HelperPanel: View {
    let core: HelperCore
    let close: () -> Void

    var body: some View {
        let health = Health.of(core.snapshot)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HealthBadge(health: health, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(health.headline).font(.headline)
                    Text(health.detail).font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let version = core.updateAvailable {
                Button("Update to \(version)…") { open("update") }
                    .buttonStyle(.link)
            }
            if let scan = core.progress {
                VStack(alignment: .leading, spacing: 6) {
                    // Each line keeps its height, so the panel stays where it is as the scan goes on.
                    Group {
                        if let fraction = scan.fraction {
                            ProgressView(value: fraction)
                        } else if scan.pause == nil {
                            ProgressView().progressViewStyle(.linear)
                        } else {
                            ProgressView(value: 0)
                        }
                    }
                    .frame(height: 8)
                    Text(Words.doing(scan))
                        .font(.caption).lineLimit(1, reservesSpace: true).truncationMode(.middle)
                        .foregroundStyle(Theme.textSecondary)
                    Text("\(Words.count(scan.checked, "file")) checked · \(Words.count(scan.threats, "threat"))")
                        .font(.caption).monospacedDigit().lineLimit(1, reservesSpace: true)
                        .foregroundStyle(Theme.textSecondary)
                    HStack {
                        Button(scan.pause == nil ? "Pause" : "Resume") {
                            scan.pause == nil ? core.pauseScan() : core.resumeScan()
                        }
                        Button("Stop") { core.stopScan() }
                    }
                    .controlSize(.small)
                    .disabled(scan.stopping)
                }
            } else {
                VStack(spacing: 8) {
                    HStack {
                        scanButton(.quick)
                        if core.dueScans.contains(.system) { scanButton(.system).buttonStyle(.borderedProminent) }
                    }
                    if core.dueScans.contains(.fullSystem) { scanButton(.fullSystem) }
                }
            }
            Divider()
            if !core.openFindings.threats.isEmpty {
                ForEach(core.openFindings.threats.prefix(3)) { finding in
                    Button { open("results") } label: {
                        Label(finding.fileName, systemImage: "exclamationmark.triangle.fill")
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Theme.alarm)
                    }
                    .buttonStyle(.plain)
                }
            }
            let others = core.openFindings.forOtherSystems.count
            if others > 0 {
                Button { open("results") } label: {
                    Label(Words.count(others, "file") + " for other systems to look at", systemImage: "info.circle")
                }
                .buttonStyle(.plain)
            }
            Button { open("dog-house") } label: {
                Label("Dog House: \(Words.count(core.dogHouseCount, "item"))", systemImage: "house.fill")
            }
            .buttonStyle(.plain)
            Text("Last System Scan: \(Words.ago(core.snapshot.lastSystemScan))")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            Label(core.protection.isOn ? "Automatic protection is on" : "Automatic protection is off",
                  systemImage: core.protection.isOn ? "shield.lefthalf.filled" : "shield.slash")
                .font(.caption).foregroundStyle(core.protection.isOn ? Theme.textSecondary : Theme.caution)
            Divider()
            Button("Open HealthyPaws") { open("home") }
        }
        .tint(Theme.accent)
        .padding(16)
        .frame(width: 320)
    }

    private func scanButton(_ kind: ScanKind) -> some View {
        Button { _ = core.startScan(ScanRequest(kind: kind)) } label: { Text(kind.title).frame(maxWidth: .infinity) }
    }

    private func open(_ page: String) {
        close()
        HelperDelegate.open(page)
    }
}
