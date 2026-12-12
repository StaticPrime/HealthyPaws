import AppKit
import SwiftUI

/// How to give HealthyPaws Full Disk Access, which only the person using the Mac can do.
struct FullDiskAccessView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Pug(size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Let HealthyPaws look everywhere").font(.title2.bold())
                    Text("macOS keeps Mail, Messages, browsers and more from apps until you say otherwise. Malware hides there too.")
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            step(1, "Open Full Disk Access in System Settings.")
            step(2, "Switch on HealthyPaws. If it isn’t listed, drag it into the list from your Applications folder.")
            step(3, "Come back here. This window closes by itself once HealthyPaws can look.")
            Text("Files are checked on your Mac. Nothing about them is sent anywhere.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            HStack {
                Button("Not Now") {
                    model.stopAwaitingFullDiskAccess()
                    dismiss()
                }
                Spacer()
                Button("Show HealthyPaws in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                PawButton("Open System Settings", look: .green, compact: true) { model.openFullDiskAccessSettings() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        // A sheet follows the Mac's light or dark: this green reads on its buttons in either.
        .tint(Theme.accentText)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.bold())
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.accent.opacity(0.15)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
