import Foundation
import HealthyPawsKit
import os
import PawsWire

/// Automatic protection. It watches the places things arrive and hide, waits for each changed file to be left alone,
/// checks it, and moves a definite threat to the Dog House. Only what changes is read: nothing is gone through again.
@MainActor
final class Protector {
    /// Which Mac it watches. The self-test gives it a pretend one, inside a folder of its own.
    nonisolated struct Surroundings: Sendable {
        var home: String
        var temporary: [String]
        var applications: [String]
        /// When set, only this folder is watched, and only disks mounted inside it are looked at.
        var confinedTo: String?

        static var mac: Surroundings {
            let home = NSHomeDirectory()
            let temporary = [_CS_DARWIN_USER_TEMP_DIR, _CS_DARWIN_USER_CACHE_DIR].compactMap { name -> String? in
                var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
                guard confstr(name, &buffer, buffer.count) > 0, let real = realpath(&buffer, nil) else { return nil }
                defer { free(real) }
                return String(cString: real)
            }
            return Surroundings(home: home, temporary: temporary, applications: ["/Applications", home + "/Applications"])
        }
    }

    /// What its findings are recorded under: there's no scan in History for each look.
    static let scanID = UUID(uuidString: "50415753-0000-0000-0000-000000000001")!
    /// More threats than this within ten minutes are more likely a definition gone wrong, so the rest are only told.
    private static let mostMoves = 20
    /// A change record older than this isn't gone back through: a System Scan is long due by then.
    private static let longestAway: TimeInterval = 7 * 24 * 60 * 60
    /// The least time between two looks for missed changes.
    private static let catchUpGap: TimeInterval = 5 * 60

    private unowned let core: HelperCore
    private let surroundings: Surroundings
    private let queue: ChangeQueue
    private var filter: ProtectionFilter
    private var places: [WatchedPlace] = []
    private var browsers: [Browser] = []
    private var watcher: Watcher?
    private var watched: [String] = []
    private var mounts: Mounts?
    private var configuring: Task<Void, Never>?
    private var configured = Date.distantPast
    private var waking: Task<Void, Never>?
    /// What's being checked: changed files, whole folders, and disks just attached. Each takes its own turn, so a big
    /// one doesn't hold up the others.
    private nonisolated enum Lane { case files, folders, disks, missed }
    private var looking: Task<Void, Never>?
    private var folding: Task<Void, Never>?
    private var walking: Task<Void, Never>?
    private var folders: [String] = []
    private var disks: [String] = []
    /// Folders macOS lost track of changes in, and when its record of them was last whole.
    private var missed: (folders: Set<String>, since: Date)?
    private var catching: Task<Void, Never>?
    private var isCatchingUp = false
    private var caughtUp = Date.distantPast
    private var inUse: [Lane: Set<SignatureType>] = [:]
    private var runs: [ScanRun] = []
    /// What was checked while a scan had the engines, with fewer types than are wanted: checked again after it.
    private var afterScan: Set<String> = []
    private var disksAfterScan: [String] = []
    /// What couldn't be moved, so it isn't tried over and over.
    private var refused: Set<String> = []
    /// Goes up each time protection stops: what was found before then isn't moved.
    private var generation = 0
    private var preloaded = Date.distantPast
    private var savedPoint = Date.distantPast
    private var moves: [Date] = []
    /// What's been told about already, so a file that keeps changing isn't announced again and again.
    private var told: Set<String> = []
    private var lastChecked: String?
    private var lastCheckedAt: Date?
    private let log = Logger(subsystem: PawsIdentifiers.helper, category: "Protection")

    init(core: HelperCore, surroundings: Surroundings = .mac) {
        self.core = core
        self.surroundings = surroundings
        filter = ProtectionFilter(.init(home: surroundings.home))
        queue = ChangeQueue(filter: filter)
    }

    var isBusy: Bool { looking != nil || folding != nil || walking != nil || isCatchingUp }
    var isOn: Bool { watcher != nil }
    /// The definition types the checks under way are using: they mustn't be taken from under them.
    var holds: Set<SignatureType>? {
        inUse.isEmpty ? nil : inUse.values.reduce(into: []) { $0.formUnion($1) }
    }
    var browserFolders: [String] { browsers.flatMap(\.folders) }

    // MARK: What's watched

    /// Reads again what there is to watch, and starts or stops watching as the settings say.
    func configure() {
        configuring?.cancel()
        guard core.settings.protectsAutomatically else { return stop() }
        configured = Date()
        let settings = core.settings
        let surroundings = surroundings
        let own = core.ownFolders
        let access = core.hasFullDiskAccess
        configuring = Task { [weak self] in
            let setup = await Task.detached(priority: .utility) {
                Self.filterSetup(surroundings, settings: settings, own: own, hasFullDiskAccess: access)
            }.value
            guard !Task.isCancelled else { return }
            self?.apply(setup)
        }
    }

    /// What's watched on this Mac, which is also what a Quick Scan goes through. It reads the browsers' settings, so
    /// it's worked out off the main thread.
    nonisolated static func filterSetup(_ surroundings: Surroundings, settings: PawsSettings, own: [String],
                                        hasFullDiskAccess: Bool) -> ProtectionFilter.Setup {
        ProtectionFilter.Setup(home: surroundings.home, temporary: surroundings.temporary,
                               browsers: Browsers.installed(home: surroundings.home, applications: surroundings.applications),
                               added: settings.watchedFolders, excluded: settings.exclusions, own: own,
                               hasFullDiskAccess: hasFullDiskAccess)
    }

    /// Where files arrive or get passed on, which is where other systems' malware is looked for. It reads the browsers'
    /// settings and the list of disks, so it's worked out off the main thread.
    nonisolated static func arrivalPlaces(_ surroundings: Surroundings) -> ArrivalPlaces {
        let browsers = Browsers.installed(home: surroundings.home, applications: surroundings.applications)
        return ArrivalPlaces(home: surroundings.home, downloads: browsers.flatMap(\.downloads),
                             disks: Volumes.attached().map(\.path))
    }

    /// Looks every so often for new browsers, and for download folders changed in their settings.
    func refresh() {
        if isOn, Date().timeIntervalSince(configured) > 10 * 60 { configure() }
    }

    private func apply(_ setup: ProtectionFilter.Setup) {
        filter = ProtectionFilter(setup)
        queue.use(filter)
        browsers = setup.browsers
        places = filter.places.filter { FileManager.default.fileExists(atPath: $0.path) }
        let roots = surroundings.confinedTo.map { [$0] } ?? filter.roots
        if watcher == nil || roots != watched { watch(roots) }
        if mounts == nil {
            mounts = Mounts { [weak self] volume in Task { @MainActor in self?.mounted(volume) } }
        }
        publish()
    }

    private func watch(_ roots: [String]) {
        var since = watcher?.latest
        if watcher == nil {
            since = resumePoint()
            queue.isWhole(at: since.flatMap { _ in core.saved.watched?.date } ?? Date())
        }
        watcher?.stop()
        let queue = queue
        let own = core.serviceFolders + [core.folder.path]
        watcher = Watcher(roots: roots, excluding: own, since: since) { [weak self] events in
            if events.contains(where: { StartupCheck.isStartupPlace($0.path) }) {
                Task { @MainActor in self?.core.startupChanged() }
            }
            // The files are looked at on the watcher's own thread.
            let added = queue.take(events)
            guard added.count > 0 || added.sawDownloadStarting || !added.lost.isEmpty else { return }
            Task { @MainActor in self?.took(added) }
        }
        watched = roots
        if watcher == nil { log.error("Watching for changes couldn’t start") }
    }

    /// Where the last run left off, if its record of changes is still the disk's.
    private func resumePoint() -> UInt64? {
        guard surroundings.confinedTo == nil, let point = core.saved.watched,
              point.record == Watcher.record(of: surroundings.home),
              Date().timeIntervalSince(point.date) < Self.longestAway else { return nil }
        return point.event
    }

    private func savePoint() {
        guard surroundings.confinedTo == nil, queue.isEmpty, folders.isEmpty, disks.isEmpty, missed == nil, !isBusy,
              let watcher,
              Date().timeIntervalSince(savedPoint) > 10, let record = Watcher.record(of: surroundings.home) else { return }
        savedPoint = Date()
        core.saved.watched = HelperCore.WatchPoint(event: watcher.latest, record: record, date: Date())
        core.save()
    }

    func stop() {
        generation += 1
        configuring?.cancel()
        waking?.cancel()
        walking?.cancel()
        catching?.cancel()
        catching = nil
        isCatchingUp = false
        missed = nil
        watcher?.stop()
        watcher = nil
        mounts?.stop()
        mounts = nil
        queue.removeAll()
        folders = []
        disks = []
        afterScan = []
        disksAfterScan = []
        refused = []
        runs.forEach { $0.stop() }
        // Turned on again, it starts from that moment.
        if core.saved.watched != nil {
            core.saved.watched = nil
            core.save()
        }
        publish()
    }

    private func publish() {
        let status = ProtectionStatus(isOn: isOn, places: places, browsers: browsers, lastChecked: lastChecked,
                                      lastCheckedAt: lastCheckedAt)
        guard status != core.protection else { return }
        core.protection = status
        core.changed()
    }

    // MARK: Changes

    private func took(_ added: ChangeQueue.Added) {
        if added.sawDownloadStarting { preload() }
        if !added.lost.isEmpty { lost(added.lost, since: added.lostSince) }
        schedule()
    }

    private func lost(_ paths: [String], since: Date) {
        // What was already gone back over needn't be read again.
        let since = max(since, caughtUp)
        missed = ((missed?.folders ?? []).union(paths), min(missed?.since ?? since, since))
        catchUp()
    }

    /// macOS drops changes when a great many come at once, and says so over and over while they do. One look covers
    /// them all: it reads only what changed in the meantime, waits for a scan to finish, and comes no more often than
    /// every few minutes.
    private func catchUp(after delay: TimeInterval = 10) {
        guard isOn, catching == nil, missed != nil else { return }
        let wait = max(delay, caughtUp.addingTimeInterval(Self.catchUpGap).timeIntervalSinceNow)
        catching = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            while self?.core.isWorking == true, !Task.isCancelled { try? await Task.sleep(for: .seconds(30)) }
            guard !Task.isCancelled, let self, let missed = self.missed else { return }
            self.missed = nil
            let (started, generation) = (Date(), generation)
            isCatchingUp = true
            let checked = await check(missed.folders.sorted(), lane: .missed, changedSince: missed.since)
            guard generation == self.generation else { return }
            isCatchingUp = false
            catching = nil
            core.unloadLater()
            if checked {
                caughtUp = started
                catchUp()
                savePoint()
            } else {
                // Nothing to check with yet: it's still to be done.
                self.missed = ((self.missed?.folders ?? []).union(missed.folders), missed.since)
                catchUp(after: 60)
            }
        }
    }

    /// A download has started: the engines are got ready, so it's checked the moment it's done.
    private func preload() {
        guard !isBusy, !core.isScanning, core.saved.definitions.isReady, Date().timeIntervalSince(preloaded) > 30 else { return }
        preloaded = Date()
        Task { [weak core] in
            _ = await core?.enginesForProtection()
            core?.unloadLater()
        }
    }

    private func schedule() {
        waking?.cancel()
        guard isOn, looking == nil, let due = queue.nextDue else { return }
        waking = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.05, due.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.look()
        }
    }

    private func look() {
        guard isOn, looking == nil else { return }
        // A folder can hold a great many files, so it's gone through on the side: single files don't wait for it.
        var files: [String] = []
        for path in queue.ready() {
            var info = stat()
            if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
                if !folders.contains(path) { folders.append(path) }
            } else {
                files.append(path)
            }
        }
        goThroughFolders()
        guard !files.isEmpty else { return schedule() }
        looking = Task { [weak self] in
            await self?.check(files, lane: .files)
            guard let self else { return }
            looking = nil
            core.unloadLater()
            schedule()
            savePoint()
        }
    }

    private func goThroughFolders() {
        guard isOn, folding == nil, !folders.isEmpty else { return }
        let next = folders
        folders = []
        folding = Task { [weak self] in
            await self?.check(next, lane: .folders)
            guard let self else { return }
            folding = nil
            core.unloadLater()
            goThroughFolders()
            savePoint()
        }
    }

    /// A scan has ended, and the engines are protection's again.
    func scanEnded() {
        guard isOn else { return }
        for path in afterScan { queue.add(path, delay: 1) }
        disks += disksAfterScan
        afterScan = []
        disksAfterScan = []
        schedule()
        walk()
    }

    // MARK: Disks

    private func mounted(_ volume: Volumes.Volume) {
        guard isOn, core.settings.scansNetworkDisks || !volume.isNetwork, !filter.isIgnored(volume.path) else { return }
        if let confined = surroundings.confinedTo, !volume.path.hasPrefix(confined + "/") { return }
        log.info("A disk was attached")
        disks.append(volume.path)
        if !volume.isNetwork, !Mounts.isDiskImage(volume.path) { core.onNotice(.disk(volume.path)) }
        walk()
    }

    private func walk() {
        guard isOn, walking == nil, !disks.isEmpty else { return }
        let disk = disks.removeFirst()
        walking = Task { [weak self] in
            // A moment for the disk to finish arriving.
            try? await Task.sleep(for: .seconds(1))
            let started = self?.generation
            if await self?.check([disk], lane: .disks) == false {
                // Nothing to check it with yet: it's still to be gone through, whole.
                try? await Task.sleep(for: .seconds(60))
                if let self, started == generation { disks.append(disk) }
            }
            guard let self else { return }
            walking = nil
            core.unloadLater()
            walk()
        }
    }

    // MARK: Checking

    /// Checks files and folders. A disk just attached is gone through whole, and with `changedSince` only what has
    /// changed since then is read. False when there was nothing to check with.
    @discardableResult
    private func check(_ paths: [String], lane: Lane, changedSince: Date? = nil) async -> Bool {
        let started = generation
        let disk = lane == .disks ? paths.first : nil
        // First what there is to read: most changes are to files no scan reads, and the engines needn't wake for those.
        let everyFileType = core.settings.scansEveryFileType
        let wanted = Set(core.settings.types(deep: core.settings.protectionIsDeep))
        let filter = filter
        let roots = await Task.detached(priority: .utility) {
            Self.worthReading(paths, disk: disk, filter: filter, types: wanted, everyFileType: everyFileType)
        }.value
        guard isOn, started == generation, !roots.isEmpty else { return true }
        guard core.saved.definitions.isReady, let engines = await core.enginesForProtection() else {
            // Nothing to check with yet: try again in a little while.
            if lane != .disks, lane != .missed, started == generation {
                for path in paths { queue.add(path, delay: 60) }
            }
            return false
        }
        guard isOn, started == generation else { return true }
        // A scan with fewer types than are wanted has the engines: these are checked again once it's over.
        if core.isScanning, !wanted.isSubset(of: engines.types) {
            if lane == .missed { return false }
            if let disk {
                if !disksAfterScan.contains(disk) { disksAfterScan.append(disk) }
            } else if afterScan.count < 5000 {
                afterScan.formUnion(paths)
            }
        }
        inUse[lane] = engines.types
        let types = engines.types

        var setup = ScanRun.Setup(request: ScanRequest(kind: .files, paths: roots),
                                  plan: ScanPlan(steps: [ScanPlan.Step(step: .files, roots: roots)]), types: types,
                                  everyFileType: everyFileType, excluded: core.excludedFromScans, keys: engines.keys,
                                  expectedFiles: roots.count)
        setup.id = Self.scanID
        setup.width = 2
        setup.browsers = browserFolders
        if core.settings.otherSystems == .arrivals {
            let surroundings = surroundings
            setup.otherSystemsIn = await Task.detached(priority: .utility) { Self.arrivalPlaces(surroundings) }.value
            guard isOn, started == generation else {
                inUse[lane] = nil
                return true
            }
        }
        setup.only = { path, info in
            if let changedSince, !ChangeQueue.changed(info, since: changedSince) { return false }
            if let disk, path == disk || path.hasPrefix(disk + "/") { return !filter.isIgnored(path) }
            return filter.wants(path, info)
        }
        let found = Collected()
        let store = core.store
        let run = ScanRun(setup: setup, checker: Engines(scanner: core.scanner, engine: core.engine), cache: core.cache,
                          isAllowed: { (try? store.isAllowed(hash: $0)) == true },
                          found: { finding in
                              var finding = finding
                              finding.automatic = true
                              // Said to be fine, or taken out of the Dog House on purpose: left where it is.
                              guard !AutomaticMoves.isSettled(finding.path, store: store) else { return }
                              if let kept = try? store.record(finding) { found.add(kept) }
                          })
        runs.append(run)
        // Going through a disk waits for the battery and the heat; checking a download doesn't.
        let holding = disk == nil && changedSince == nil ? nil : Task {
            while !Task.isCancelled {
                run.hold(MacState.reasonToWait())
                try? await Task.sleep(for: .seconds(5))
            }
        }
        let ended = await withCheckedContinuation { done in run.start { done.resume(returning: $0) } }
        holding?.cancel()
        runs.removeAll { $0 === run }
        inUse[lane] = nil

        let current = run.progress.current
        if !current.isEmpty {
            lastChecked = current
            lastCheckedAt = Date()
        } else if ended.record.unchanged > 0, let first = roots.first {
            lastChecked = first
            lastCheckedAt = Date()
        }
        await act(on: found.all, since: started)
        publish()
        return true
    }

    /// The folders, and the files a scan would read.
    private nonisolated static func worthReading(_ paths: [String], disk: String?, filter: ProtectionFilter,
                                                 types: Set<SignatureType>, everyFileType: Bool) -> [String] {
        paths.filter { path in
            var info = stat()
            guard lstat(path, &info) == 0 else { return false }
            if info.st_mode & S_IFMT == S_IFDIR { return true }
            return (path == disk || filter.wants(path, info))
                && ScanRun.reads(path, types: types, everyFileType: everyFileType)
        }
    }

    /// Moves what's certain to the Dog House, and tells what was done and what's left to decide.
    private func act(on findings: [Finding], since started: Int) async {
        guard !findings.isEmpty else { return }
        // Turned off meanwhile: what was found is listed, and stays where it is.
        guard started == generation else { return core.reload() }
        moves.removeAll { Date().timeIntervalSince($0) > 10 * 60 }
        let limit = Self.mostMoves - moves.count
        let (store, dogHouse, skipping) = (core.store, core.dogHouse, refused)
        let outcome = await Task.detached(priority: .userInitiated) {
            AutomaticMoves.move(findings, dogHouse: dogHouse, store: store, limit: limit, skipping: skipping)
        }.value
        refused.formUnion(outcome.refused)
        moves += Array(repeating: Date(), count: outcome.moved.count)
        core.reload()
        if !outcome.moved.isEmpty { core.onNotice(.moved(outcome.moved)) }
        let new = outcome.left.filter { told.insert($0.path + "\n" + $0.name).inserted }
        if !new.threats.isEmpty {
            core.onNotice(.attention(new.threats, reason: outcome.reason))
            core.askGuardDogToWatch(new.threats)
        }
        if !new.forOtherSystems.isEmpty { core.onNotice(.otherSystems(new.forOtherSystems.count)) }
    }

    /// Findings as the scan's threads report them.
    nonisolated final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var findings: [Finding] = []

        func add(_ finding: Finding) {
            lock.lock()
            findings.append(finding)
            lock.unlock()
        }

        var all: [Finding] {
            lock.lock()
            defer { lock.unlock() }
            return findings
        }
    }
}
