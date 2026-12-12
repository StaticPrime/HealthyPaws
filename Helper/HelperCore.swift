import AppKit
import HealthyPawsKit
import Observation
import os
import PawsWire
import PuggleLink

/// Everything HealthyPaws knows and does, in HealthyPaws Helper. The window and the menu bar both show what's here, and
/// ask for changes through `handle`.
@Observable
@MainActor
final class HelperCore {
    /// What's kept between runs besides History and the settings.
    struct Saved: Codable {
        var definitions = DefinitionsStatus()
        var fingerprints: [String: String] = [:]
        /// How many files the last finished scan of each kind went through.
        var expectedFiles: [String: Int] = [:]
        var nextDefinitionsCheck: Date?
        /// When the community rules were last asked for, whether or not they came.
        var communityAskedAt: Date?
        // Added since the first version, so optional: records without them are still read.
        var firstRun: Date?
        var reminders: ReminderClock?
        /// For each schedule, when it was last seen to: set up, changed or started.
        var scheduled: [String: Date]?
        /// How far through macOS's record of changes automatic protection has got.
        var watched: WatchPoint?
        /// When each app last asked HealthyPaws to check something.
        var linkAsked: [String: Date]?
        /// What the person said about working with each app, and when.
        var links: [String: LinkConsent]?
        /// PMail has been in touch about working together, so it can be asked about.
        var pMailLinks: Bool?
    }

    struct WatchPoint: Codable {
        var event: UInt64
        /// Which disk's record the number is from.
        var record: String
        var date: Date
    }

    // MARK: What the window and the panel show

    private(set) var settings: PawsSettings
    var saved: Saved
    var progress: ScanProgress? { didSet { if progress != oldValue { changed() } } }
    var result: ScanRecord?
    private(set) var openFindings: [Finding] = []
    private(set) var dogHouseCount = 0
    private(set) var revision = 0
    private(set) var lastSystemScan: Date?
    private(set) var lastFullScan: Date?
    private(set) var lastQuickScan: Date?
    /// The last scan of any kind that ran to the end, which other apps are told of.
    private(set) var lastScan: ScanRecord?
    private(set) var hasFullDiskAccess = false
    var updateAvailable: String? { didSet { changed() } }
    /// How automatic protection stands, and the most pressing reminder.
    var protection = ProtectionStatus()
    var urgency = Urgency.none
    /// The longer scans that are due, which the menu-bar panel offers beside a Quick Scan.
    var dueScans: [ScanKind] = []
    /// The last Mac health report, and whether one is being made.
    var healthReport: HealthReport?
    var isCheckingHealth = false

    // MARK: Its parts

    @ObservationIgnored let folder: URL
    @ObservationIgnored let store: PawsStore
    @ObservationIgnored let cache: ScanCache
    @ObservationIgnored let dogHouse: DogHouse
    @ObservationIgnored let scanner = ScannerClient()
    @ObservationIgnored let engine = EngineClient()
    @ObservationIgnored let updater = UpdaterClient()
    @ObservationIgnored let log = Logger(subsystem: PawsIdentifiers.helper, category: "Helper")
    @ObservationIgnored let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    @ObservationIgnored var run: ScanRun?
    @ObservationIgnored var scanTask: Task<Void, Never>?
    /// The scan being got ready or run, and whether Pause was asked for before it could start.
    @ObservationIgnored var preparing: ScanRequest?
    @ObservationIgnored var pausedEarly = false
    /// What the rule engine was last given.
    @ObservationIgnored var rulesLoaded: String?
    @ObservationIgnored var closing: Task<Void, Never>?
    @ObservationIgnored var engines: Loaded?
    @ObservationIgnored var protector: Protector?
    /// The definitions being loaded for automatic protection, which a scan mustn't load over.
    @ObservationIgnored var loadingForProtection: Set<SignatureType>?
    /// Apps were asked to be checked while a lighter health check ran.
    @ObservationIgnored var wantsAppCheck = false
    @ObservationIgnored var startupCheck: Task<Void, Never>?
    @ObservationIgnored var guardDog = GuardDogClient()
    /// The apps whose question, whether to work together, is on screen.
    @ObservationIgnored var asking: Set<LinkCaller> = []
    /// When PMail last said its own question was on its screen.
    @ObservationIgnored var pMailAskedAt: Date?
    /// Checks other apps asked for, waiting or under way. They go one at a time.
    @ObservationIgnored var linkChecks = 0
    @ObservationIgnored var linkTurn: Task<Void, Never>?
    /// The definition types one of those checks has the engines with.
    @ObservationIgnored var linkHolds: Set<SignatureType>?
    @ObservationIgnored var isLoadingForLink = false
    /// Threats found in files other apps had checked, so they can be moved if that's asked.
    @ObservationIgnored var linkFound: [UUID: LinkFound] = [:]
    @ObservationIgnored var linkFoundOrder: [UUID] = []
    /// Which Mac is protected and Quick Scanned. The self-test gives a pretend one.
    @ObservationIgnored var surroundings = Protector.Surroundings.mac
    @ObservationIgnored private var ticks: Timer?
    @ObservationIgnored private var lastEmptied = Date.distantPast
    /// Told when anything shown has changed.
    @ObservationIgnored var onChange: () -> Void = {}
    /// Told of what the person should hear about.
    @ObservationIgnored var onNotice: (Notice) -> Void = { _ in }
    /// Set by HealthyPaws Helper: checks for a new version of the app, asking about one it finds.
    @ObservationIgnored var checkForAppUpdates: () -> Void = {}
    /// Set by HealthyPaws Helper: each check for definitions is followed by a look for a newer app.
    @ObservationIgnored var onDefinitionsChecked: () -> Void = {}

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Records hold the names of people's files: nobody else on this Mac reads them.
        chmod(folder.path, 0o700)
        store = try PawsStore(file: folder.appendingPathComponent("HealthyPaws.sqlite"))
        cache = try ScanCache(file: folder.appendingPathComponent("ScanCache.sqlite"))
        dogHouse = DogHouse(folder: folder.appendingPathComponent("Dog House.noindex", isDirectory: true),
                            store: store, administrator: AdminFiles())
        settings = Self.read(PawsSettings.self, from: folder.appendingPathComponent("Settings.json")) ?? PawsSettings()
        saved = Self.read(Saved.self, from: folder.appendingPathComponent("State.json")) ?? Saved()
        saved.definitions.isUpdating = false
        healthReport = Self.read(HealthReport.self, from: folder.appendingPathComponent("MacHealth.json"))
        // Databases that have gone missing are as good as never downloaded.
        if let definitions = PawsIdentifiers.definitionsFolder(),
           !FileManager.default.fileExists(atPath: definitions.path) {
            saved.definitions.versions = nil
        }
        if saved.firstRun == nil {
            saved.firstRun = Date()
            save()
        }
        hasFullDiskAccess = MacState.hasFullDiskAccess()
        log.notice("Full Disk Access: \(self.hasFullDiskAccess ? "given" : "not given", privacy: .public)")
        reload()
    }

    private static func read<T: Decodable>(_ type: T.Type, from file: URL) -> T? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func write(_ value: some Encodable, to name: String) {
        do {
            try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
        } catch {
            log.error("Saving \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func save() { write(saved, to: "State.json") }

    func changed() { onChange() }

    /// Reads again what History and the Dog House hold.
    func reload(counting: Bool = true) {
        var open = (try? store.openFindings()) ?? []
        // What has since been removed by something else needs nothing done.
        for index in open.indices.reversed() where Darwin.access(open[index].path, F_OK) != 0 && errno == ENOENT {
            open[index].state = .gone
            try? store.update(open[index])
            open.remove(at: index)
        }
        openFindings = open
        dogHouseCount = (try? store.dogHouseCount()) ?? 0
        lastSystemScan = (try? store.lastCompleted([.system, .fullSystem]))?.finishedAt
        lastFullScan = (try? store.lastCompleted([.fullSystem]))?.finishedAt
        lastQuickScan = (try? store.lastCompleted([.quick]))?.finishedAt
        lastScan = try? store.lastCompleted(ScanKind.allCases)
        if counting { revision += 1 }
        changed()
    }

    var snapshot: HelperSnapshot {
        let shift = Self.clockShift
        var snapshot = HelperSnapshot(version: version, hasFullDiskAccess: hasFullDiskAccess, settings: settings,
                                      scan: progress, result: result, definitions: saved.definitions,
                                      lastSystemScan: lastSystemScan.map { $0 - shift },
                                      lastFullScan: lastFullScan.map { $0 - shift },
                                      lastQuickScan: lastQuickScan.map { $0 - shift }, openFindings: openFindings,
                                      dogHouseCount: dogHouseCount, revision: revision, updateAvailable: updateAvailable)
        snapshot.protection = protection
        snapshot.urgency = urgency
        snapshot.macHealth = healthSummary
        snapshot.workingWith = [LinkCaller.guardDog, .pMail, .tidyPaws].filter { consent(with: $0).isOn == true }
        return snapshot
    }

    // MARK: Ticking over

    func start() {
        countCommunityRules()
        refreshRules()
        // With nothing to check files against, that can't wait. What's merely due is left to `tick`.
        if saved.definitions.versions == nil { updateDefinitions() }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        ticks = timer
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.woke() }
        }
        protector = Protector(core: self, surroundings: surroundings)
        protector?.configure()
        markSchedules()
        tick()
        // Left a minute, so opening the Helper stays quick.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.checkHealthIfOld()
        }
    }

    private func tick() {
        refreshAccess()
        if Date() >= (saved.nextDefinitionsCheck ?? .distantPast) { updateDefinitions() }
        retryCommunityRules()
        if Date().timeIntervalSince(lastEmptied) > 24 * 60 * 60 {
            lastEmptied = Date()
            let days = settings.emptiesDogHouseAfterDays
            if days > 0 {
                dogHouse.empty(olderThan: days)
                reload()
            }
        }
        refreshRules()
        protector?.refresh()
        remind()
        runSchedules()
        if healthReport != nil { checkHealthIfOld() }
    }

    private func woke() {
        if Date() >= (saved.nextDefinitionsCheck ?? .distantPast) { updateDefinitions() }
        runSchedules()
    }

    /// Looks again at whether Full Disk Access has been given or taken away.
    func refreshAccess() {
        let access = MacState.hasFullDiskAccess()
        if access != hasFullDiskAccess {
            hasFullDiskAccess = access
            log.notice("Full Disk Access: \(access ? "given" : "not given", privacy: .public)")
            protector?.configure()
            changed()
        }
    }

    // MARK: Definitions

    /// Notices when macOS has updated Apple's rules; they're compiled again before the next scan.
    func refreshRules() {
        let version = AppleRules.newest()?.version
        if version != saved.definitions.appleVersion {
            saved.definitions.appleVersion = version
            save()
            changed()
        }
    }

    /// Checks for new virus definitions, and with them the community rules for whoever has turned those on: once a day at
    /// most, whoever asks, and not while a check is running already.
    func updateDefinitions(done: (@MainActor () -> Void)? = nil) {
        if let done { updateWaiters.append(done) }
        guard !saved.definitions.isUpdating else { return }
        guard !saved.definitions.isFresh() else { return answerWaiters() }
        saved.definitions.isUpdating = true
        changed()
        let community = settings.usesCommunityRules
        if community { saved.communityAskedAt = Date() }
        updater.update(community: community) { [weak self] reply in
            Task { @MainActor in self?.finishUpdate(reply, askedForCommunity: community) }
        }
    }

    @ObservationIgnored private var updateWaiters: [@MainActor () -> Void] = []

    private func answerWaiters() {
        let waiting = updateWaiters
        updateWaiters = []
        waiting.forEach { $0() }
    }

    /// The community rules alone, for when they're turned on and the definitions aren't due. The updater fetches each
    /// once a day at most.
    private func updateCommunityRules() {
        guard !saved.definitions.isUpdating else { return }
        saved.definitions.isUpdating = true
        saved.communityAskedAt = Date()
        changed()
        updater.communityRules { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.saved.definitions.isUpdating = false
                self.countCommunityRules()
                self.save()
                self.changed()
                self.answerWaiters()
            }
        }
    }

    /// While any of the community rules are more than a day old, they're tried again every few hours.
    private func retryCommunityRules() {
        guard settings.usesCommunityRules,
              Date().timeIntervalSince(saved.communityAskedAt ?? .distantPast) >= DefinitionsStatus.retryEvery,
              PawsIdentifiers.rulesFolder().map({ CommunityRules.isDue(in: $0) }) == true else { return }
        updateCommunityRules()
    }

    /// What's said of the community rules: what's on this Mac of them, while they're on.
    private func countCommunityRules() {
        let held = settings.usesCommunityRules ? PawsIdentifiers.rulesFolder().map(CommunityRules.summary) : nil
        saved.definitions.communityRules = (held?.total ?? 0) > 0 ? held?.total : nil
        saved.definitions.communityUpdated = held?.updated
        saved.definitions.communityCounts = held?.counts
    }

    private func finishUpdate(_ reply: UpdateReply, askedForCommunity: Bool) {
        var status = saved.definitions
        status.isUpdating = false
        status.lastChecked = Date()
        status.error = nil
        if let versions = reply.versions { status.versions = versions }
        // Once a day. A check that fails leaves them old, so it's tried again every few hours, each Mac at a slightly
        // different moment; with nothing at all to check files against, much sooner.
        var wait = DefinitionsStatus.checkEvery
        switch reply.outcome {
        case .updated:
            status.lastSucceeded = Date()
            status.lastUpdated = Date()
            if let summary = reply.summary {
                status.counts = summary.counts
                saved.fingerprints = summary.fingerprints
            }
        case .upToDate:
            status.lastSucceeded = Date()
            status.lastUpdated = status.lastUpdated ?? Date()
        case .failed:
            status.error = reply.message ?? "The update failed."
            wait = status.versions == nil ? 10 * 60 : DefinitionsStatus.retryEvery + .random(in: 0 ... 30 * 60)
        case .slowDown:
            status.error = "The definitions’ server asked HealthyPaws to wait. It tries again tomorrow."
            wait = 24 * 60 * 60
        }
        saved.definitions = status
        saved.nextDefinitionsCheck = Date() + wait
        countCommunityRules()
        save()
        changed()
        onDefinitionsChecked()
        // Turned on while this check was on its way, so it didn't ask for them. Whoever waits, waits for those too.
        if settings.usesCommunityRules && !askedForCommunity { return updateCommunityRules() }
        answerWaiters()
    }

    // MARK: Settings

    func change(_ new: PawsSettings) {
        guard new != settings else { return }
        let old = settings
        settings = new
        write(new, to: "Settings.json")
        if new.usesCommunityRules != old.usesCommunityRules {
            // What's on the Mac already is used at once. A check that's due brings the rest with it.
            countCommunityRules()
            save()
            if new.usesCommunityRules {
                saved.definitions.isFresh() ? updateCommunityRules() : updateDefinitions()
            }
        }
        markSchedules(was: old)
        // How often a scan is wanted changes what's due.
        remind(telling: false)
        if new.protectsAutomatically != old.protectsAutomatically || new.watchedFolders != old.watchedFolders
            || new.exclusions != old.exclusions {
            protector?.configure()
        }
        changed()
    }
}
