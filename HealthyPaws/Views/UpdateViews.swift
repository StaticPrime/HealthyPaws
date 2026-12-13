import HealthyPawsKit
import SwiftUI

/// Said across the top when there's a newer version of HealthyPaws: found by HealthyPaws Helper, or by the check as
/// HealthyPaws opened.
struct UpdateBanner: View {
    let model: AppModel

    var body: some View {
        if let version = model.snapshot?.updateAvailable ?? model.updater.found {
            BackdropNote(symbol: "arrow.down.circle.fill", text: "HealthyPaws \(version) is available.") {
                Button("Update…") { model.updater.install() }
                    .buttonStyle(PillButtonStyle(prominent: true))
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
        }
    }
}

/// Tells its content whether there's nothing to update, and asks again each minute, so that what's said of it, and
/// Update Now, change by themselves as the hour since the last check runs out.
struct UpToDateReader<Content: View>: View {
    let model: AppModel
    @ViewBuilder var content: (Bool) -> Content

    var body: some View {
        TimelineView(.periodic(from: model.snapshot?.definitions.lastSucceeded ?? .now, by: 60)) { _ in
            content(model.isUpToDate)
        }
    }
}

/// How an update is getting on.
struct UpdateSheet: View {
    let updater: AppUpdater

    var body: some View {
        VStack(spacing: 14) {
            Pug(size: 90)
            switch updater.stage {
            case .idle:
                EmptyView()
            case .checking:
                Text("Checking for updates…").font(.headline)
                ProgressView()
                Button("Cancel") { updater.cancel() }
            case let .downloading(version, received, size):
                Text("Downloading HealthyPaws \(version)").font(.headline)
                ProgressView(value: Double(received), total: Double(max(size, 1)))
                Text("\(received.formatted(.byteCount(style: .file))) of \(size.formatted(.byteCount(style: .file)))")
                    .font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                Button("Cancel") { updater.cancel() }
            case let .installing(version, fraction, phase, started):
                Text("Installing HealthyPaws \(version)").font(.headline)
                if started {
                    ProgressView(value: fraction)
                    Text(phase).font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView()
                    Text("Waiting for an administrator’s password…").font(.caption).foregroundStyle(Theme.textSecondary)
                }
            case .restarting:
                Text("Opening the new version…").font(.headline)
                ProgressView()
            case let .notice(title, detail):
                Text(title).font(.headline).multilineTextAlignment(.center)
                Text(detail).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("OK") { updater.dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
        .interactiveDismissDisabled()
    }
}
