import AppKit
import HealthyPawsKit
import SwiftUI

/// What starts by itself, whether apps are as their developers signed them, and who can watch the Mac. It reports:
/// nothing here is moved or changed but when asked, for a launch agent or daemon or timed job, or a permission left
/// over from an app that's gone.
struct MacHealthView: View {
    @Bindable var model: AppModel
    @State private var onlyConcerns = false
    @State private var search = ""

    private var summary: HealthSummary { model.snapshot?.macHealth ?? HealthSummary() }
    private var busy: Bool { model.snapshot == nil || model.snapshot?.scan != nil }

    var body: some View {
        Group {
            if let report = model.macHealth {
                checked(report)
            } else {
                landing
            }
        }
        .confirmationDialog(model.askingToRemove.map { "Remove “\($0.name)” from “\($0.access.title)”?" } ?? "",
                            isPresented: Binding(get: { model.askingToRemove != nil },
                                                 set: { if !$0 { model.askingToRemove = nil } }),
                            presenting: model.askingToRemove) { grant in
            Button("Remove", role: .destructive) { model.removePermission(grant) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The app is no longer on this Mac. If you install it again, it will ask for this permission afresh.")
        }
        .confirmationDialog(model.askingToRemoveStartup.map { "Remove “\($0.name)”?" } ?? "",
                            isPresented: Binding(get: { model.askingToRemoveStartup != nil },
                                                 set: { if !$0 { model.askingToRemoveStartup = nil } }),
                            presenting: model.askingToRemoveStartup) { entry in
            Button("Remove", role: .destructive) { model.changeStartup(entry, .remove) }
            if entry.isOn { Button("Switch Off Instead") { model.changeStartup(entry, .switchOff) } }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text(Self.removal(entry))
        }
        // A look that's more than a day old is taken again as the page opens.
        .task(id: model.snapshot?.macHealth == nil) { model.checkHealthIfOld() }
    }

    /// Before the first look: the pug, how it stands, and Check Now.
    private var landing: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 48) {
                PugDisc(size: 260, busy: summary.isChecking)
                firstLook
            }
            HStack(spacing: 32) {
                PugDisc(size: 190, busy: summary.isChecking)
                firstLook
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var firstLook: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageTitle("Mac Health")
            Text(summary.headline)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.onBackdrop)
            Text(summary.detail)
                .font(.title3)
                .foregroundStyle(Theme.onBackdropSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PawButton("Check Now", busy: summary.isChecking) {
                if !summary.isChecking { model.perform(.checkHealth) }
            }
            .disabled(model.snapshot == nil)
            .padding(.top, 12)
        }
        .frame(maxWidth: 420, alignment: .leading)
    }

    /// The title, how the checks stand, then the parts down the left and the open one's list on a panel.
    private func checked(_ report: HealthReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                PageTitle("Mac Health")
                Spacer(minLength: 20)
                PageSearchField(prompt: "Name or place", text: $search)
            }
            status
            unread(report)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(AppModel.HealthPart.allCases, id: \.self) { part($0, report) }
                    Toggle("Only what stands out", isOn: $onlyConcerns)
                        .toggleStyle(.checkbox)
                        .foregroundStyle(Theme.onBackdrop)
                        .padding(.top, 6)
                        .padding(.leading, 4)
                }
                .frame(width: 210)
                ListPanel {
                    Group {
                        switch model.healthPart {
                        case .startup: startup(report)
                        case .apps: apps(report)
                        case .privacy: privacy(report)
                        }
                    }
                    // Buttons' words in the green that reads on the panel, light or dark.
                    .tint(Theme.accentText)
                }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 22)
        .padding(.bottom, 24)
    }

    private var status: some View {
        HStack(spacing: 14) {
            IconTile(symbol: summary.symbol, palette: summary.warnings > 0 ? .orange : .green, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.headline)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onBackdrop)
                // No `fixedSize` outside the lists: it makes the window's smallest height taller than the window is
                // allowed to be, which hides the end of the list.
                Text(summary.detail)
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
            }
            Spacer(minLength: 12)
            if summary.isChecking {
                ProgressView().controlSize(.small).accessibilityLabel("Checking")
            } else {
                Button("Check Now") { model.perform(.checkHealth) }
                    .buttonStyle(PillButtonStyle())
                    .disabled(model.snapshot == nil)
            }
        }
    }

    @ViewBuilder private func unread(_ report: HealthReport) -> some View {
        if !report.unread.isEmpty {
            BackdropNote(symbol: "lock.fill", text: report.unread.joined(separator: " ")) {
                if !report.fullAccess {
                    Button("Give Full Disk Access…") { model.showsFullDiskAccess = true }
                        .buttonStyle(PillButtonStyle())
                        .fixedSize()
                }
            }
        }
    }

    /// One of the parts, as a card that opens it, with how many of its things to look at.
    private func part(_ part: AppModel.HealthPart, _ report: HealthReport) -> some View {
        let selected = model.healthPart == part
        let warnings = switch part {
        case .startup: report.startup.count { $0.concerns.level == .warning }
        case .apps: report.apps.count { $0.concerns.level == .warning }
        case .privacy: report.privacy.count { $0.concerns.level == .warning }
        }
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button { model.healthPart = part } label: {
            HStack(spacing: 12) {
                IconTile(symbol: part.symbol, palette: part.palette, size: 34)
                Text(part.title)
                    .font(.headline)
                    .foregroundStyle(Theme.onBackdrop)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if warnings > 0 {
                    Text(warnings.formatted())
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.onBackdrop)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .backdropCard(radius: 16)
            .overlay {
                if selected { shape.strokeBorder(.white.opacity(0.7), lineWidth: 2) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(warnings > 0 ? "\(part.title), \(Words.count(warnings, "warning"))" : part.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                          concerns: entry.concerns,
                          busy: model.changingStartup == entry.id ? "Changing" : nil) {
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
                    if StartupControl.canChange(entry) {
                        Divider()
                        Button(entry.isOn ? "Switch Off" : "Switch On") {
                            model.changeStartup(entry, entry.isOn ? .switchOff : .switchOn)
                        }
                        .disabled(model.changingStartup != nil)
                        Button("Remove…") { model.askingToRemoveStartup = entry }.disabled(model.changingStartup != nil)
                    }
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
                  busy: model.removing == grant.id ? "Removing" : nil) {
            Button("Open Settings…") { Self.open(grant.access.settingsURL) }
            if let path = grant.path, Self.exists(path) {
                Button("Show in Finder") { Self.reveal(path) }
                Button("Check with Deep Scan") { model.scan(.files, paths: [path], deep: true) }.disabled(busy)
                Button("Copy Path") { Self.copy(path) }
            }
        }
    }

    // MARK: Helpers

    /// What removing a startup item does, and what may undo it.
    private static func removal(_ entry: StartupEntry) -> String {
        if entry.kind == .cronJob {
            return "It’s taken out of your timed jobs, and that can’t be undone. Switched off, it stays listed, to switch on again."
        }
        var words = [entry.isOn ? "It stops now and won’t start again." : "It won’t start again.",
                     "It goes to the Dog House, where you can put it back."]
        if StartupControl.needsAdministrator(entry, .remove) { words.append("An administrator’s password is needed.") }
        if let app = StartupControl.app(of: entry) {
            let name = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
            words.append("\(name) is still installed, and may add it again when it opens.")
        }
        return words.joined(separator: " ")
    }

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
    /// What's being done to it, said in place of the buttons while it is.
    var busy: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    IconTile(symbol: symbol, palette: .slate, size: 28)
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
            if let busy {
                ProgressView().controlSize(.small).accessibilityLabel(busy)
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
}

private extension AppModel.HealthPart {
    var symbol: String {
        switch self {
        case .startup: "power"
        case .apps: "checkmark.seal.fill"
        case .privacy: "hand.raised.fill"
        }
    }

    var palette: TilePalette {
        switch self {
        case .startup: .coral
        case .apps: .blue
        case .privacy: .violet
        }
    }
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

// MARK: Shared with Dog House and History

/// A search field on a backdrop, frosted, beside a page's title.
struct PageSearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.onBackdropSecondary)
                .accessibilityHidden(true)
            // The prompt at 0.75, which reads at 4.6:1 or better on the field.
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.75)))
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.onBackdrop)
                .accessibilityLabel("Search")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(width: 240)
        .backdropCard(radius: 10)
    }
}

/// A solid panel for a page's list, in the Mac's own light or dark rather than the backdrop's, since a list is read
/// closely and picked from.
struct ListPanel<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var scheme = MacLook.scheme(NSApp.effectiveAppearance)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .foregroundStyle(Theme.textPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
            .environment(\.colorScheme, scheme)
            .onReceive(NSApp.publisher(for: \.effectiveAppearance)) { scheme = MacLook.scheme($0) }
    }
}

/// The Mac's own light or dark, which the window's backdrops set aside.
private enum MacLook {
    static func scheme(_ appearance: NSAppearance) -> ColorScheme {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}
