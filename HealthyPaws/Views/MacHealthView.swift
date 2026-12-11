import AppKit
import HealthyPawsKit
import SwiftUI

/// What starts by itself, whether apps are as their developers signed them, and who can watch the Mac. It reports:
/// nothing here is moved or changed, but for a permission left over from an app that's gone, when asked.
struct MacHealthView: View {
    @Bindable var model: AppModel
    @State private var onlyConcerns = false
    @State private var search = ""

    private var summary: HealthSummary { model.snapshot?.macHealth ?? HealthSummary() }
    private var busy: Bool { model.snapshot == nil || model.snapshot?.scan != nil }

    var body: some View {
        VStack(spacing: 0) {
            header.padding([.horizontal, .top], 20)
            if let report = model.macHealth {
                unread(report)
                controls
                switch model.healthPart {
                case .startup: startup(report)
                case .apps: apps(report)
                case .privacy: privacy(report)
                }
            } else {
                ContentUnavailableView {
                    Label(summary.headline, systemImage: "stethoscope")
                } description: {
                    Text(summary.detail)
                }
            }
        }
        .searchable(text: $search, prompt: "Name or place")
        .confirmationDialog(model.askingToRemove.map { "Remove “\($0.name)” from “\($0.access.title)”?" } ?? "",
                            isPresented: Binding(get: { model.askingToRemove != nil },
                                                 set: { if !$0 { model.askingToRemove = nil } }),
                            presenting: model.askingToRemove) { grant in
            Button("Remove", role: .destructive) { model.removePermission(grant) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The app is no longer on this Mac. If you install it again, it will ask for this permission afresh.")
        }
        // A look that's more than a day old is taken again as the page opens.
        .task(id: model.snapshot?.macHealth == nil) { model.checkHealthIfOld() }
    }

    private var header: some View {
        Card {
            HStack(spacing: 16) {
                Image(systemName: summary.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(summary.tint)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(summary.tint.opacity(0.14)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.headline).font(.title2.bold())
                    // No `fixedSize` outside the lists: it makes the window's smallest height taller than the window is
                    // allowed to be, which hides the end of the list.
                    Text(summary.detail).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                if summary.isChecking {
                    ProgressView().controlSize(.small).accessibilityLabel("Checking")
                } else {
                    Button("Check Now") { model.perform(.checkHealth) }
                        .glassButton()
                        .controlSize(.large)
                        .disabled(model.snapshot == nil)
                }
            }
        }
    }

    @ViewBuilder private func unread(_ report: HealthReport) -> some View {
        if !report.unread.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(Theme.caution)
                Text(report.unread.joined(separator: " "))
                Spacer(minLength: 0)
                if !report.fullAccess { Button("Give Full Disk Access…") { model.showsFullDiskAccess = true } }
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
        }
    }

    private var controls: some View {
        HStack {
            Picker("Show", selection: $model.healthPart) {
                ForEach(AppModel.HealthPart.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Toggle("Only what stands out", isOn: $onlyConcerns)
                .toggleStyle(.checkbox)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// Those that stand out first, then by name.
    private func shown<Item>(_ items: [Item], name: (Item) -> String, place: (Item) -> String,
                             concerns: (Item) -> [Concern]) -> [Item] {
        items.filter { item in
            (!onlyConcerns || !concerns(item).isEmpty)
                && (search.isEmpty || name(item).localizedCaseInsensitiveContains(search)
                    || place(item).localizedCaseInsensitiveContains(search))
        }
        .sorted { a, b in
            let (one, other) = (concerns(a).level?.rawValue ?? 0, concerns(b).level?.rawValue ?? 0)
            return one != other ? one > other : name(a).localizedStandardCompare(name(b)) == .orderedAscending
        }
    }

    // MARK: Startup Items

    private func startup(_ report: HealthReport) -> some View {
        let entries = shown(report.startup, name: \.name, place: \.path, concerns: \.concerns)
        return List {
            ForEach(entries) { entry in
                let file = [entry.program, entry.path].compactMap { $0 }.first(where: Self.exists)
                HealthRow(icon: Self.icon(entry.program), symbol: Self.symbol(entry.kind), name: entry.name,
                          signature: entry.signature,
                          about: [entry.kind.title, entry.isOn ? nil : "Switched off",
                                  entry.kind == .cronJob || entry.kind == .shellProfile ? nil : entry.detail],
                          lines: [Self.exists(entry.path) ? Words.path(entry.path) : nil,
                                  entry.program == entry.path ? nil : entry.program.map { "Runs " + Words.path($0) },
                                  entry.kind == .cronJob || entry.kind == .shellProfile ? entry.detail : nil],
                          concerns: entry.concerns) {
                    if Self.exists(entry.path) { Button("Show in Finder") { Self.reveal(entry.path) } }
                    if let program = entry.program, program != entry.path, Self.exists(program) {
                        Button("Show What It Runs") { Self.reveal(program) }
                    }
                    if let file {
                        Button("Check with Deep Scan") { model.scan(.files, paths: [file], deep: true) }.disabled(busy)
                    }
                    if entry.kind == .profile { Button("Open Profiles Settings") { Self.open(Self.profilesPane) } }
                    if entry.kind == .backgroundItem { Button("Open Login Items") { HelperRegistration.openLoginItemsSettings() } }
                    if let program = entry.program { Button("Copy Path") { Self.copy(program) } }
                }
            }
            HStack {
                Text("macOS keeps its own list of login items.").foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("Open Login Items") { HelperRegistration.openLoginItemsSettings() }
            }
            .padding(.vertical, 4)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: App Trust

    private func apps(_ report: HealthReport) -> some View {
        let records = shown(report.apps, name: \.name, place: \.path, concerns: \.concerns)
        return List(records) { app in
            HealthRow(icon: Self.icon(app.path), symbol: "app", name: app.name, signature: app.signature,
                      about: [app.version.isEmpty ? nil : "Version \(app.version)", app.signature.developer],
                      lines: [Words.path(app.path)], concerns: app.concerns) {
                Button("Show in Finder") { Self.reveal(app.path) }
                Button("Check with Deep Scan") { model.scan(.files, paths: [app.path], deep: true) }.disabled(busy)
                Button("Copy Path") { Self.copy(app.path) }
            }
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if report.apps.isEmpty {
                ContentUnavailableView(summary.isChecking ? "Looking at your apps…" : "Your apps haven’t been checked yet",
                                       systemImage: "app.badge.checkmark")
            } else if records.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No app stands out" : "No app matches",
                                       systemImage: "checkmark.circle")
            }
        }
    }

    // MARK: Privacy

    private func privacy(_ report: HealthReport) -> some View {
        let grants = shown(report.privacy, name: \.name, place: { $0.path ?? $0.client }, concerns: \.concerns)
        let unlisted = onlyConcerns || !search.isEmpty ? [] : report.unlisted
        return List {
            ForEach(PrivacyGrant.Access.allCases, id: \.self) { access in
                let holders = grants.filter { $0.access == access }
                if !holders.isEmpty {
                    Section {
                        ForEach(holders) { grant in row(grant) }
                    } header: {
                        sectionHeader(access)
                    }
                } else if unlisted.contains(access) {
                    Section {
                        Text("macOS doesn’t let apps see who may do this. You can check in System Settings.")
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.vertical, 4)
                    } header: {
                        sectionHeader(access)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .overlay {
            if grants.isEmpty, unlisted.isEmpty {
                ContentUnavailableView(!report.fullAccess ? "Needs Full Disk Access"
                                       : report.privacy.isEmpty ? "Nothing is listed" : "Nothing stands out",
                                       systemImage: "eye.slash")
            }
        }
    }

    private func sectionHeader(_ access: PrivacyGrant.Access) -> some View {
        HStack {
            Text(access.title).font(.headline)
            Spacer()
            Button("Open Settings…") { Self.open(access.settingsURL) }
                .controlSize(.small)
                .accessibilityLabel("Open Settings for \(access.title)")
        }
    }

    private func row(_ grant: PrivacyGrant) -> some View {
        HealthRow(icon: Self.icon(grant.path), symbol: "app.dashed", name: grant.name, signature: grant.signature,
                  about: [grant.signature?.developer], lines: [grant.path.map(Words.path) ?? grant.client],
                  concerns: grant.concerns,
                  // System Settings doesn't show what's left over from a removed app, so it's taken back here.
                  remove: LeftoverPermission.canRemove(grant) ? { model.askingToRemove = grant } : nil,
                  isRemoving: model.removing == grant.id) {
            Button("Open Settings…") { Self.open(grant.access.settingsURL) }
            if let path = grant.path, Self.exists(path) {
                Button("Show in Finder") { Self.reveal(path) }
                Button("Check with Deep Scan") { model.scan(.files, paths: [path], deep: true) }.disabled(busy)
                Button("Copy Path") { Self.copy(path) }
            }
        }
    }

    // MARK: Helpers

    private static let profilesPane = URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension")!

    private static func symbol(_ kind: StartupEntry.Kind) -> String {
        switch kind {
        case .launchDaemon: "gearshape.2"
        case .launchAgent: "person.crop.circle"
        case .backgroundItem: "app.badge"
        case .loginHook: "person.badge.key"
        case .cronJob: "clock"
        case .shellProfile: "terminal"
        case .pamModule: "key"
        case .authPlugin: "lock"
        case .profile: "person.badge.shield.checkmark"
        case .browserExtension: "puzzlepiece.extension"
        case .nativeHelper: "puzzlepiece"
        case .browserPolicy: "slider.horizontal.3"
        }
    }

    /// The icon of the app something is, or is inside.
    private static func icon(_ path: String?) -> NSImage? {
        guard let path, let end = path.range(of: ".app/") ?? path.range(of: ".app", options: [.anchored, .backwards])
        else { return nil }
        let app = String(path[..<end.lowerBound]) + ".app"
        return exists(app) ? NSWorkspace.shared.icon(forFile: app) : nil
    }

    private static func exists(_ path: String) -> Bool {
        path.hasPrefix("/") && FileManager.default.fileExists(atPath: path)
    }

    private static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private static func open(_ url: URL) { NSWorkspace.shared.open(url) }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// One thing that was looked at: what it is, who signed it, and what stands out.
private struct HealthRow<Actions: View>: View {
    let icon: NSImage?
    let symbol: String
    let name: String
    let signature: CodeSignature?
    let about: [String?]
    let lines: [String?]
    let concerns: [Concern]
    /// Offered as a button of its own, in place of the menu.
    var remove: (() -> Void)?
    var isRemoving = false
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: symbol).font(.title3).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
                    if let signature { badge(signature) }
                }
                let about = about.compactMap { $0 }.joined(separator: " · ")
                if !about.isEmpty { Text(about).lineLimit(2) }
                ForEach(Array(lines.compactMap { $0 }.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(Theme.textSecondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
                ForEach(concerns, id: \.self) { concern in
                    Label(concern.text,
                          systemImage: concern.level == .warning ? "exclamationmark.triangle.fill" : "info.circle")
                        .font(.callout)
                        .foregroundStyle(concern.level == .warning ? Theme.overdue : Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if isRemoving {
                ProgressView().controlSize(.small).accessibilityLabel("Removing")
                    .frame(maxHeight: .infinity)
            } else if let remove {
                Button("Remove", action: remove)
                    .accessibilityLabel("Remove \(name)")
                    .frame(maxHeight: .infinity)
            } else {
                Menu {
                    actions
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More about \(name)")
            }
        }
        .padding(.vertical, 5)
        .contextMenu {
            if let remove { Button("Remove…", action: remove) } else { actions }
        }
    }

    private func badge(_ signature: CodeSignature) -> some View {
        let tint = signature.isVerified ? Theme.accent
            : [.broken, .revoked, .missing].contains(signature.signer) ? Theme.alarm
            : signature.signer == .unreadable ? Theme.textSecondary : Theme.caution
        return Text(signature.title)
            .font(.caption)
            .foregroundStyle(signature.isVerified ? Theme.accentText : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}

/// How the checks stand, in words: Home's card and the page itself say the same.
extension HealthSummary {
    var headline: String {
        if checkedAt == nil { return isChecking ? "Taking a first look…" : "Not checked yet" }
        return warnings > 0 ? "\(Words.count(warnings, "thing")) to look at" : "Nothing stands out"
    }

    var detail: String {
        guard let checkedAt else { return "What starts by itself, and who can watch your Mac." }
        var parts = [isChecking ? "Checking now…" : "Checked \(Words.ago(checkedAt).lowercased())"]
        if notices > 0 { parts.append("\(notices.formatted())\(warnings > 0 ? " more" : "") worth knowing") }
        return parts.joined(separator: " · ")
    }

    var symbol: String { warnings > 0 ? "exclamationmark.triangle.fill" : "stethoscope" }
    var tint: Color { warnings > 0 ? Theme.overdue : Theme.accent }
}

/// Removing malware that takes passwords doesn't take those back, so this says what does.
struct StealerAdviceView: View {
    @State var isOpen: Bool

    // Not a `DisclosureGroup`, which a list splits into two rows; and no `fixedSize`, which outside a list makes the
    // window's smallest height enormous.
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(Theme.overdue)
                    Text("\(StealerAdvice.title). What to do now").font(.headline)
                    Spacer(minLength: 0)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").foregroundStyle(Theme.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                ForEach(Array(StealerAdvice.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1).").monospacedDigit()
                        Text(step)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.overdue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
