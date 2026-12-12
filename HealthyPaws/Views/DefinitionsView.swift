import HealthyPawsKit
import PawsWire
import PuggleLink
import SwiftUI

/// What files are checked against, and how fresh it is.
struct DefinitionsView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle("Definitions")
                if let snapshot = model.snapshot {
                    UpToDateReader(model: model) { status(snapshot.definitions, upToDate: $0) }
                    types(snapshot.definitions)
                    community(snapshot.definitions)
                } else {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text("Waking HealthyPaws Helper…").font(.title3).foregroundStyle(Theme.onBackdropSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(pictureAnchor)
    }

    /// Where the page opens scrolled to: at the top, but for `-HPSnapshots`, the picture of the community rules opens
    /// at the foot, where their card is.
    private var pictureAnchor: UnitPoint? {
        #if DEBUG
        if Snapshots.isWanted, model.settings.usesCommunityRules { return .bottom }
        #endif
        return nil
    }

    /// How fresh they are, with Update Now as the paw button when they could be fresher.
    private func status(_ definitions: DefinitionsStatus, upToDate: Bool) -> some View {
        let updating = definitions.isUpdating || model.isUpdatingNow
        return Card {
            HStack(alignment: .center, spacing: 16) {
                IconTile(symbol: definitions.error != nil ? "exclamationmark.triangle.fill"
                         : definitions.isReady ? "checkmark" : "arrow.down.circle.fill",
                         palette: definitions.error != nil ? .amber : .green, size: 50)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline(definitions, upToDate: upToDate))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .fixedSize(horizontal: false, vertical: true)
                    if let versions = definitions.versions {
                        Text(version(versions)).font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                    }
                    if let error = definitions.error {
                        Text(error).foregroundStyle(Theme.onBackdropCaution).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("They’re kept up to date by themselves, at least once a day. HealthyPaws never restarts your Mac.")
                        .font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let look = model.appLook {
                        Text(app(look)).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if !upToDate {
                    PawButton("Update Now", busy: updating) { model.updateNow() }
                        .disabled(updating)
                } else if updating {
                    ProgressView().controlSize(.small).tint(Theme.onBackdrop)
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
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What each scan checks for").font(.headline)
                    Text("A Quick Scan checks for Mac threats alone, so it stays quick. Your own profiles choose theirs."
                         + (model.worksWith(.guardDog) ? " What GuardDog sends has a column of its own." : ""))
                        .font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 9) {
                    GridRow {
                        Text("Type").gridColumnAlignment(.leading)
                        Text("System Scan")
                        Text("Deep Scan")
                        if model.worksWith(.guardDog) { Text(LinkCaller.guardDog.name) }
                        if model.worksWith(.pMail) { Text(LinkCaller.pMail.name) }
                        Text("Definitions").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(Theme.onBackdropSecondary)
                    ForEach(Array(SignatureType.allCases.enumerated()), id: \.element) { index, type in
                        Divider()
                        GridRow {
                            HStack(spacing: 12) {
                                IconTile(symbol: type.symbol, palette: .at(index), size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(type.title)
                                    Text(type.explanation).font(.caption).foregroundStyle(Theme.onBackdropSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            uses(type, in: \.systemTypes, "System Scan")
                            uses(type, in: \.deepTypes, "Deep Scan")
                            if model.worksWith(.guardDog) {
                                uses(type, in: \.guardDogTypes, LinkCaller.guardDog.name)
                            }
                            if model.worksWith(.pMail) {
                                uses(type, in: \.pMailTypes, LinkCaller.pMail.name)
                            }
                            Text(definitions.count(of: type)?.formatted() ?? "—").monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    /// Whether a scan, or a check for GuardDog or PMail, looks for a type. Mac threats can't be unticked.
    private func uses(_ type: SignatureType, in types: WritableKeyPath<PawsSettings, Set<SignatureType>>,
                      _ scan: String) -> some View {
        Toggle("\(scan) checks for \(type.title)", isOn: Binding(
            get: { type == .mac || model.settings[keyPath: types].contains(type) },
            set: { on in
                if on { model.settings[keyPath: types].insert(type) } else { model.settings[keyPath: types].remove(type) }
            }))
            .toggleStyle(TickBoxStyle())
            .disabled(type == .mac)
    }

    private func community(_ definitions: DefinitionsStatus) -> some View {
        let isOn = Binding(get: { model.settings.usesCommunityRules }, set: { model.settings.usesCommunityRules = $0 })
        return Card {
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: "person.3.fill", palette: .violet, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Community rules").font(.headline)
                    Text("An extra: security researchers’ rules for more malware, spyware and adware. They’re newer and "
                         + "less tried than Apple’s and Cisco’s, so they can flag files that are fine. What they find is "
                         + "reported for you to decide, never moved by itself. While this is on, they’re counted with each "
                         + "type above. While it’s off, none are downloaded or checked.")
                        .font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Toggle("Use community rules", isOn: isOn)
                        .toggleStyle(.switch)
                        .labelsHidden()
                    if isOn.wrappedValue {
                        Text(definitions.communityRules?.formatted() ?? "—").monospacedDigit()
                        if let updated = definitions.communityUpdated {
                            Text("Fetched \(Words.ago(updated).lowercased())")
                                .font(.caption).foregroundStyle(Theme.onBackdropSecondary)
                        }
                    }
                }
            }
        }
    }
}

private extension SignatureType {
    /// The picture on each type's tile.
    var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .windows: "pc"
        case .documents: "doc.text.fill"
        case .linux: "terminal.fill"
        case .web: "globe"
        case .mobile: "iphone"
        case .email: "envelope.fill"
        case .media: "photo.fill"
        case .other: "ellipsis"
        }
    }
}
