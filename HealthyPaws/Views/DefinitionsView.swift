import HealthyPawsKit
import PawsWire
import PuggleLink
import SwiftUI

/// What files are checked against, and how fresh it is.
struct DefinitionsView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let snapshot = model.snapshot {
                    UpToDateReader(model: model) { status(snapshot.definitions, upToDate: $0) }
                    types(snapshot.definitions)
                    apple(snapshot.definitions)
                } else {
                    ProgressView("Waking HealthyPaws Helper…")
                        .padding(.top, 120)
                }
            }
            .padding(28)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
    }

    private func status(_ definitions: DefinitionsStatus, upToDate: Bool) -> some View {
        Card {
            HStack(spacing: 14) {
                Image(systemName: definitions.error != nil ? "exclamationmark.triangle"
                      : definitions.isReady ? "checkmark.circle" : "arrow.down.circle")
                    .font(.largeTitle)
                    .foregroundStyle(definitions.error != nil ? Theme.caution : Theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline(definitions, upToDate: upToDate)).font(.title2.bold())
                    if let versions = definitions.versions {
                        Text(version(versions)).font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    if let error = definitions.error {
                        Text(error).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("They update by themselves, every few hours. HealthyPaws never restarts your Mac.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let look = model.appLook {
                        Text(app(look)).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if definitions.isUpdating || model.isUpdatingNow { ProgressView().controlSize(.small) }
                if !upToDate {
                    Button("Update Now") { model.updateNow() }
                        .controlSize(.large)
                        .disabled(definitions.isUpdating || model.isUpdatingNow)
                }
            }
        }
    }

    /// What Update Now found about HealthyPaws itself.
    private func app(_ look: AppUpdater.Look) -> String {
        switch look {
        case let .newer(version): "HealthyPaws \(version) is available."
        case .current: "HealthyPaws \(AppModel.version) is the newest version."
        case .unanswered: "HealthyPaws couldn’t check for a new version of itself. Try again in a little while."
        case .cannot: "This copy of HealthyPaws doesn’t update itself."
        }
    }

    private func headline(_ definitions: DefinitionsStatus, upToDate: Bool) -> String {
        if definitions.isUpdating { return "Updating…" }
        guard definitions.isReady else { return "Not downloaded yet" }
        if upToDate, definitions.error == nil { return "Everything is up to date" }
        return "Checked \(Words.ago(definitions.lastChecked).lowercased())"
    }

    private func version(_ versions: DefinitionVersions) -> String {
        var text = "Version \(versions.daily).\(versions.main).\(versions.bytecode)"
        if let built = versions.built { text += ", built \(built.formatted(.dateTime.day().month().year()))" }
        return text
    }

    /// Each type of threat, how many definitions it has, and which scans check for it.
    private func types(_ definitions: DefinitionsStatus) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What each scan checks for").font(.headline)
                    Text("A Quick Scan checks for Mac threats alone, so it stays quick. Your own profiles choose theirs."
                         + (partners.isEmpty ? "" : " What \(partners.map(\.name).joined(separator: " and ")) "
                            + (partners.count == 1 ? "sends has a column of its own." : "send has columns of their own."))
                         + (partners.contains(.pMail) ? " PMail’s is for attachments; mail it has checked for phishing is "
                            + "checked for that alone." : ""))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("Type").gridColumnAlignment(.leading)
                        Text("System Scan")
                        Text("Deep Scan")
                        ForEach(partners, id: \.self) { Text($0.name) }
                        Text("Definitions").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                    ForEach(SignatureType.allCases, id: \.self) { type in
                        Divider()
                        GridRow {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(type.title)
                                Text(type.explanation).font(.caption).foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            uses(type, in: \.systemTypes, "System Scan")
                            uses(type, in: \.deepTypes, "Deep Scan")
                            ForEach(partners, id: \.self) { partner in
                                uses(type, in: partner == .pMail ? \.pMailTypes : \.guardDogTypes, partner.name,
                                     always: PawsSettings.always(for: partner))
                            }
                            Text(definitions.counts[type.rawValue]?.formatted() ?? "—").monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    /// The apps with a column: those HealthyPaws is working with.
    private var partners: [LinkCaller] { [.guardDog, .pMail].filter(model.worksWith) }

    /// Whether a scan, or a check for another app, looks for a type. Some can't be unticked: Mac threats everywhere,
    /// and for PMail the scams that come by email.
    private func uses(_ type: SignatureType, in types: WritableKeyPath<PawsSettings, Set<SignatureType>>,
                      _ scan: String, always: Set<SignatureType> = [.mac]) -> some View {
        Toggle("\(scan) checks for \(type.title)", isOn: Binding(
            get: { always.contains(type) || model.settings[keyPath: types].contains(type) },
            set: { on in
                if on { model.settings[keyPath: types].insert(type) } else { model.settings[keyPath: types].remove(type) }
            }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(always.contains(type))
    }

    private func apple(_ definitions: DefinitionsStatus) -> some View {
        Card {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple’s malware rules").font(.headline)
                    Text("Every scan uses them. macOS keeps them up to date, and HealthyPaws reads them where they are.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(definitions.appleRules > 0 ? definitions.appleRules.formatted() : "—").monospacedDigit()
                    if let version = definitions.appleVersion {
                        Text("Version \(version)").font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }
}
