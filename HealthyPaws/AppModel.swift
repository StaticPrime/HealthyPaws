import AppKit
import HealthyPawsKit
import Observation
import os
import PawsWire
import PuggleLink
import UniformTypeIdentifiers

/// What the editor is changing: one of the built-in scans, or one of the person's own.
struct ScanDraft: Identifiable {
    enum Subject { case system, deep, profile }

    var subject: Subject
    var profile: ScanProfile
    var isNew = false
    var id: UUID { profile.id }
}

/// What the window shows, as HealthyPaws Helper tells it, and what it asks the Helper to do.
@Observable
@MainActor
final class AppModel {
    enum Page: String, CaseIterable, Identifiable {
        case home, scan, macHealth = "mac-health", profiles, dogHouse = "dog-house", history, statistics, definitions

        var id: Self { self }

        var title: String {
            switch self {
            case .home: "Home"
            case .scan: "Scan"
            case .macHealth: "Mac Health"
            case .profiles: "Profiles"
            case .statistics: "Statistics"
            case .dogHouse: "Dog House"
            case .history: "History"
            case .definitions: "Definitions"
            }
        }

        var symbol: String {
            switch self {
            case .home: "pawprint"
            case .scan: "magnifyingglass"
            case .macHealth: "stethoscope"
            case .profiles: "slider.horizontal.3"
            case .statistics: "chart.bar"
            case .dogHouse: "house"
            case .history: "clock.arrow.circlepath"
            case .definitions: "books.vertical"
            }
        }
    }

    enum SettingsTab: String { case general, protection, notifications, dogHouse, integrations }

    /// The parts of the Mac Health page.
    enum HealthPart: CaseIterable {
        case startup, apps, privacy

        var title: String {
            switch self {
            case .startup: "Startup Items"
            case .apps: "App Trust"
            case .privacy: "Privacy"
            }
        }
    }

    var page = Page.home
    var healthPart = HealthPart.startup
    var settingsTab = SettingsTab.general
    /// Set to have the window open Settings.
    var wantsSettings = false
    private(set) var snapshot: HelperSnapshot?
    private(set) var dogHouse: [DogHouseItem] = []
    private(set) var history = HistoryPage()
    private(set) var macHealth: HealthReport?
    /// The left-over permission being asked about, and the one being removed.
    var askingToRemove: PrivacyGrant?
    private(set) var removing: PrivacyGrant.ID?
    /// The startup item being asked about removing, and the one being changed.
    var askingToRemoveStartup: StartupEntry?
    private(set) var changingStartup: StartupEntry.ID?
    /// How GuardDog, PMail and TidyPaws stand with HealthyPaws, once asked.
    private(set) var integrations: IntegrationsStatus?
    @ObservationIgnored private var sampleNetwork: NetworkSummary?
    private(set) var helper = HelperRegistration.State.enabled
    /// Something that went wrong, to say once.
    var problem: String?
    var showsFullDiskAccess = false
    /// Files and folders gathered on the Scan page, waiting to be checked together.
    private(set) var targets: [URL] = []
    /// Whether they're to be checked with Deep Scan's types too.
    var deepTargets = false
    /// Findings unticked on the Scan page, which its buttons leave out. Kept here, so one unticked while a scan runs
    /// stays unticked when it ends.
    var leftOut: Set<UUID> = []
    /// The scan whose settings are being edited.
    var editing: ScanDraft?

    let updater = AppUpdater()
    /// Update Now is at work.
    private(set) var isUpdatingNow = false
    /// What it found about HealthyPaws itself.
    private(set) var appLook: AppUpdater.Look?

    /// Whether there's nothing for Update Now to get, so it isn't offered and the headings say so instead: the
    /// definitions' server answered within the day, and there's no newer HealthyPaws known of, or still to be asked about.
    var isUpToDate: Bool {
        guard let snapshot, !isUpdatingNow, !snapshot.definitions.isUpdating, snapshot.updateAvailable == nil,
              snapshot.definitions.isFresh() else { return false }
        return switch appLook {
        case nil, .current?, .cannot?: true
        case .newer?, .unanswered?: false
        }
    }

    @ObservationIgnored private let connection = HelperConnection()
    @ObservationIgnored private let log = Logger(subsystem: PawsIdentifiers.app, category: "Helper")
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var seenRevision = -1
    @ObservationIgnored private var seenHealth: Date?
    @ObservationIgnored private var restarted = false
    @ObservationIgnored private var accessRestart = Date.distantPast
    /// Kept between runs: macOS may have the app quit and open again as Full Disk Access is given.
    private static let awaitingAccess = "awaitingFullDiskAccess"
    private static let fullDiskAccessPane =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    @ObservationIgnored private var isSample = false
    /// Set by Help ▸ Uninstall HealthyPaws…: the Helper is being taken out of macOS, so the window leaves it be.
    @ObservationIgnored private var leaving = false
    /// Whether the Helper's registration was made afresh this run, because it didn't answer (see `connect`).
    @ObservationIgnored private var refreshedRegistration = false

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// Whether HealthyPaws has finished opening. The window waits, out of sight, for the splash screen and the update
    /// check (see `Opening`); a model made any other way (snapshots) is open from the start.
    private(set) var hasOpened = true
    /// Files and links that came while HealthyPaws was still opening, taken once it has.
    @ObservationIgnored private var linksWhileOpening: [URL] = []

    /// As HealthyPaws starts, before its window is made: the window waits for `finishOpening`.
    func beginOpening() {
        hasOpened = false
    }

    /// The splash screen is gone: the window comes forward, and the files and links that came meanwhile are taken.
    func finishOpening() {
        guard !hasOpened else { return }
        hasOpened = true
        let links = linksWhileOpening
        linksWhileOpening = []
        if !links.isEmpty { open(links) }
    }

    init() {
        connection.onSnapshot = { [weak self] in self?.take($0) }
        connection.onLost = { [weak self] in self?.connect(after: .seconds(1)) }
    }

    var health: Health? { snapshot.map { Health.of($0) } }
    var openFindings: [Finding] { snapshot?.openFindings ?? [] }

    var settings: PawsSettings {
        get { snapshot?.settings ?? PawsSettings() }
        set {
            snapshot?.settings = newValue
            perform(.change(newValue))
        }
    }

    // MARK: Talking to the Helper

    func start() {
        guard !isSample else { return }
        helper = HelperRegistration.register()
        connect()
    }

    /// Keeps trying until the Helper answers. A Helper macOS says is registered and switched on that still doesn't answer
    /// after a few tries is most likely one launchd won't open, its registration still tied to another copy's signature:
    /// the registration is made afresh then, once a run.
    private func connect(after delay: Duration = .zero) {
        guard !leaving else { return }
        connecting?.cancel()
        connecting = Task { [weak self] in
            var wait = delay
            var failures = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled, !leaving else { return }
                if let reply = await connection.send(.watch), let snapshot = reply.snapshot {
                    helper = .enabled
                    let opening = self.snapshot == nil
                    take(snapshot)
                    if opening {
                        restartForAccess()
                        updateDefinitionsIfStale()
                    }
                    return
                }
                failures += 1
                helper = HelperRegistration.register()
                if helper == .enabled, failures >= 4, !refreshedRegistration {
                    refreshedRegistration = true
                    log.notice("HealthyPaws Helper is registered but doesn’t answer: registering it afresh")
                    helper = await Task.detached { HelperRegistration.refresh() }.value
                }
                wait = .seconds(3)
            }
        }
    }

    /// For Help ▸ Uninstall HealthyPaws…: stops talking to the Helper, which is about to be taken out of macOS, so the
    /// window doesn't open or register it again.
    func letHelperGo() {
        leaving = true
        connecting?.cancel()
        connecting = nil
    }

    /// Asks again how things stand, as the window comes forward: Full Disk Access may have been given meanwhile.
    func refresh() {
        guard !isSample, !leaving, snapshot != nil else { return }
        Task {
            if let snapshot = await connection.send(.watch)?.snapshot {
                take(snapshot)
                restartForAccess()
            }
        }
    }

    /// As the window first opens: definitions not checked lately are brought up to date, and Home says so meanwhile.
    private func updateDefinitionsIfStale() {
        guard let definitions = snapshot?.definitions, !definitions.isUpdating,
              definitions.versions == nil || (definitions.lastChecked ?? .distantPast) < Date() - 60 * 60 else { return }
        perform(.updateDefinitions)
    }

    // MARK: Full Disk Access

    func openFullDiskAccessSettings() {
        UserDefaults.standard.set(true, forKey: Self.awaitingAccess)
        NSWorkspace.shared.open(Self.fullDiskAccessPane)
    }

    func stopAwaitingFullDiskAccess() {
        if UserDefaults.standard.bool(forKey: Self.awaitingAccess) {
            UserDefaults.standard.removeObject(forKey: Self.awaitingAccess)
        }
    }

    /// A Helper that was already running when Full Disk Access was given may not have it until it's opened again, so
    /// coming back from System Settings does that.
    private func restartForAccess() {
        guard UserDefaults.standard.bool(forKey: Self.awaitingAccess), let snapshot, !snapshot.hasFullDiskAccess,
              snapshot.scan == nil, Date().timeIntervalSince(accessRestart) > 10 else { return }
        accessRestart = Date()
        restartHelper()
    }

    private func take(_ new: HelperSnapshot) {
        snapshot = new
        // After an update, the Helper still running is the old one.
        if !restarted, !new.version.isEmpty, new.version != Self.version, new.scan == nil {
            restarted = true
            restartHelper()
        }
        if new.revision != seenRevision {
            seenRevision = new.revision
            reloadRecords()
        }
        if new.macHealth?.checkedAt != seenHealth {
            seenHealth = new.macHealth?.checkedAt
            reloadHealth()
        }
        if !new.hasFullDiskAccess, !UserDefaults.standard.bool(forKey: "offeredFullDiskAccess") {
            UserDefaults.standard.set(true, forKey: "offeredFullDiskAccess")
            showsFullDiskAccess = true
        }
        if new.hasFullDiskAccess {
            showsFullDiskAccess = false
            stopAwaitingFullDiskAccess()
        }
    }

    private func reloadRecords() {
        Task {
            if let items = await connection.send(.dogHouse)?.dogHouse { dogHouse = items }
            if let records = await connection.send(.history)?.history { history = records }
        }
    }

    private func reloadHealth() {
        Task {
            if let report = await connection.send(.macHealth)?.health { macHealth = report }
        }
    }

    /// Whether the person said yes to GuardDog, PMail or TidyPaws.
    func worksWith(_ partner: LinkCaller) -> Bool { snapshot?.workingWith?.contains(partner) == true }

    /// Turns working with one of them on or off, in both.
    func setIntegration(_ partner: LinkCaller, _ on: Bool) {
        perform(.setIntegration(partner: partner, on: on))
    }

    /// How the other apps stand: asked when it's wanted, as the answer takes asking GuardDog.
    func loadIntegrations() async {
        guard !isSample, let status = await connection.send(.integrations)?.integrations else { return }
        integrations = status
    }

    /// What GuardDog has seen the program of a finding do.
    func networkSummary(_ finding: Finding) async -> NetworkSummary? {
        guard !isSample else { return sampleNetwork }
        return await connection.send(.networkSummary(finding: finding.id))?.network
    }

    /// Has the Mac looked over again if the apps haven't been gone through today.
    func checkHealthIfOld() {
        guard let health = snapshot?.macHealth, !health.isChecking,
              Date().timeIntervalSince(health.appsCheckedAt ?? .distantPast) > 24 * 60 * 60 else { return }
        perform(.checkHealth)
    }

    /// Asks the Helper to do something, and says what went wrong if it did.
    @discardableResult
    func send(_ command: HelperCommand) async -> Bool {
        guard !isSample else { return true }
        guard let reply = await connection.send(command) else {
            problem = "HealthyPaws Helper isn’t answering. Quit HealthyPaws and open it again."
            return false
        }
        if let error = reply.error { problem = error }
        return reply.error == nil
    }

    func perform(_ command: HelperCommand) {
        Task { await send(command) }
    }

    /// Takes back a permission left over from an app that's gone, once the person has said so.
    func removePermission(_ grant: PrivacyGrant) {
        guard removing == nil else { return }
        removing = grant.id
        Task {
            await send(.removePermission(client: grant.client, access: grant.access))
            if !isSample, let report = await connection.send(.macHealth)?.health { macHealth = report }
            removing = nil
        }
    }

    /// Switches a startup item off or on, or removes it, then shows what the Helper found once it had.
    func changeStartup(_ entry: StartupEntry, _ change: StartupChange) {
        guard changingStartup == nil else { return }
        changingStartup = entry.id
        Task {
            await send(.changeStartup(id: entry.id, change: change))
            if !isSample, let report = await connection.send(.macHealth)?.health { macHealth = report }
            changingStartup = nil
        }
    }

    /// Update Now: new virus definitions first, then a newer HealthyPaws if there is one.
    func updateNow() {
        guard !isUpdatingNow else { return }
        isUpdatingNow = true
        appLook = nil
        Task {
            await send(.updateDefinitions)
            // Looked for even when the definitions failed: one says nothing about the other.
            if !isSample { appLook = await updater.installIfNewer() }
            isUpdatingNow = false
        }
    }

    func restartHelper() {
        Task {
            if await send(.quit) {
                try? await Task.sleep(for: .seconds(1))
                connect()
            }
        }
    }

    // MARK: Scans

    func scan(_ kind: ScanKind, paths: [String] = [], deep: Bool = false) {
        page = .scan
        perform(.startScan(ScanRequest(kind: kind, paths: paths, deep: deep)))
    }

    func scan(profile: ScanProfile) {
        page = .scan
        perform(.startScan(ScanRequest(kind: .profile, profile: profile.id)))
    }

    // MARK: Scan settings

    /// Opens the settings of the System Scan or the Deep Scan.
    func edit(_ kind: ScanKind) {
        let deep = kind == .fullSystem
        var profile = ScanProfile(name: kind.title, target: .wholeMac, types: deep ? settings.deepTypes : settings.systemTypes,
                                  timing: deep ? settings.deepTiming : settings.systemTiming)
        // The same every time, so the sheet isn't shown afresh.
        profile.id = UUID(uuidString: deep ? "50415753-0000-0000-0000-000000000003" : "50415753-0000-0000-0000-000000000002")!
        editing = ScanDraft(subject: deep ? .deep : .system, profile: profile)
    }

    func edit(_ profile: ScanProfile) { editing = ScanDraft(subject: .profile, profile: profile) }

    func newProfile() {
        editing = ScanDraft(subject: .profile, profile: ScanProfile(name: ""), isNew: true)
    }

    func save(_ draft: ScanDraft) {
        var settings = settings
        var profile = draft.profile
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch draft.subject {
        case .system: (settings.systemTypes, settings.systemTiming) = (profile.types, profile.timing)
        case .deep: (settings.deepTypes, settings.deepTiming) = (profile.types, profile.timing)
        case .profile:
            if let index = settings.profiles.firstIndex(where: { $0.id == profile.id }) {
                settings.profiles[index] = profile
            } else {
                settings.profiles.append(profile)
            }
        }
        self.settings = settings
        editing = nil
    }

    func delete(_ profile: ScanProfile) { settings.profiles.removeAll { $0.id == profile.id } }

    /// Checks files and folders at once: those dropped on the Dock icon or sent from Finder.
    func scanFiles(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        guard !paths.isEmpty else { return }
        scan(.files, paths: paths)
    }

    /// Adds files and folders to the Scan page's list.
    func gather(_ urls: [URL]) {
        for url in urls where url.isFileURL && !targets.contains(where: { $0.path == url.path }) {
            targets.append(url)
        }
        guard !targets.isEmpty else { return }
        page = .scan
        // The list takes the place of the last scan's results. What it found stays listed.
        if snapshot?.result != nil {
            snapshot?.result = nil
            perform(.dismissResults)
        }
    }

    func remove(target: URL) { targets.removeAll { $0 == target } }

    func clearTargets() {
        targets = []
        deepTargets = false
    }

    /// Checks what's been gathered. The list is kept if the scan can't start.
    func scanTargets() {
        let request = ScanRequest(kind: .files, paths: targets.map(\.path), deep: deepTargets)
        guard !request.paths.isEmpty else { return }
        Task {
            if await send(.startScan(request)) { clearTargets() }
        }
    }

    /// Asks which files and folders to check, and adds them to the list.
    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = "Choose files and folders to check."
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        gather(panel.urls)
    }

    // MARK: Opening

    /// Files dropped on the Dock icon, and the pages the menu-bar paw asks for.
    func open(_ urls: [URL]) {
        guard hasOpened else {
            linksWhileOpening += urls
            return
        }
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { scanFiles(files) }
        for url in urls where url.scheme == HelperNames.urlScheme {
            switch url.host() {
            case "home": page = .home
            case "results", "scan": page = .scan
            case "profiles": page = .profiles
            case "dog-house": page = .dogHouse
            case "mac-health": page = .macHealth
            case "settings": showSettings(.general)
            case "update": updater.install()
            default: break
            }
        }
    }

    func showSettings(_ tab: SettingsTab) {
        settingsTab = tab
        wantsSettings = true
    }

    #if DEBUG
    /// Shows made-up records, for pictures of the window. Nothing is asked of the Helper.
    func show(sample: HelperSnapshot, dogHouse: [DogHouseItem], history: HistoryPage, macHealth: HealthReport,
              integrations: IntegrationsStatus, network: NetworkSummary?) {
        isSample = true
        snapshot = sample
        self.integrations = integrations
        sampleNetwork = network
        self.macHealth = macHealth
        self.dogHouse = dogHouse
        self.history = history
    }
    #endif
}
