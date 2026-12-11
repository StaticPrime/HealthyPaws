import Foundation
import PawsWire

/// The two engines a scan checks each file with. Both answer on any thread, exactly once.
public protocol FileChecker: Sendable {
    func checkDefinitions(_ file: FileHandle, name: String, answer: @escaping @Sendable (ScanReply) -> Void)
    func checkRules(_ file: FileHandle, answer: @escaping @Sendable (EngineScanReply) -> Void)
}

/// One scan, from start to finish, on a thread of its own. It goes through the plan's steps, leaves out what hasn't
/// changed since it was found clean, and has a few files at a time checked by the engines. With nothing to say how many
/// files there'll be, they're counted alongside.
public final class ScanRun: @unchecked Sendable {
    public struct Setup: Sendable {
        public var id = UUID()
        public var request: ScanRequest
        public var plan: ScanPlan
        public var types: Set<SignatureType>
        public var everyFileType: Bool
        public var excluded: [String]
        /// What the engines' definitions are, to tell which files need checking again.
        public var keys: ScanCache.Keys
        /// How many files the last scan of this kind went through, to say how far this one is.
        public var expectedFiles: Int?
        /// How many files are checked at once.
        public var width = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        public var maximumSize = LinkChecks.largestFile
        /// Browsers' folders besides the well-known ones, so their history and cookies stay unread.
        public var browsers: [String] = []
        /// When set, only the files it says are wanted are read.
        public var only: (@Sendable (_ path: String, _ info: stat) -> Bool)?
        /// When set, other systems' malware is only looked for there. Nil looks everywhere.
        public var otherSystemsIn: ArrivalPlaces?

        public init(request: ScanRequest, plan: ScanPlan, types: Set<SignatureType>, everyFileType: Bool = false,
                    excluded: [String] = [], keys: ScanCache.Keys, expectedFiles: Int? = nil) {
            self.request = request
            self.plan = plan
            self.types = types
            self.everyFileType = everyFileType
            self.excluded = excluded
            self.keys = keys
            self.expectedFiles = expectedFiles
        }
    }

    public struct Result: Sendable {
        public var record: ScanRecord
        /// Every file gone through, for the next scan's estimate.
        public var visited: Int
    }

    private struct State {
        var progress: ScanProgress
        var visited = 0
        var expected: Int?
        var done = false
        var tooLarge = 0
        var unreadable = 0
        var otherSystems = 0
        var asked = false
        var system: PauseReason?
        /// Resume was asked for despite the Mac's own reason to wait.
        var insisted = false
        var stopped = false
        var paused: TimeInterval = 0
        var pausedSince: Date?

        var pause: PauseReason? { asked ? .asked : insisted ? nil : system }
    }

    public let setup: Setup
    private let checker: FileChecker
    private let cache: ScanCache
    /// The name a passed-over file is remembered under, for these definition types.
    private let passedKey: String
    private let isAllowed: @Sendable (_ hash: String) -> Bool
    private let found: @Sendable (Finding) -> Void
    private let condition = NSCondition()
    private var state: State
    private let slots: DispatchSemaphore
    private let inFlight = DispatchGroup()
    /// Startup items and running programs, so the steps after them don't check them twice.
    private var early: Set<FileID> = []

    private struct FileID: Hashable {
        var device: Int32
        var inode: UInt64
    }

    public init(setup: Setup, checker: FileChecker, cache: ScanCache,
                isAllowed: @escaping @Sendable (String) -> Bool, found: @escaping @Sendable (Finding) -> Void) {
        self.setup = setup
        self.checker = checker
        self.cache = cache
        passedKey = "passed-" + setup.types.map(\.rawValue).sorted().joined(separator: ",")
        self.isAllowed = isAllowed
        self.found = found
        slots = DispatchSemaphore(value: setup.width)
        var progress = ScanProgress(id: setup.id, kind: setup.request.kind, deep: setup.request.deep,
                                    steps: [.definitions] + setup.plan.steps.map(\.step), startedAt: Date())
        progress.name = setup.request.name
        state = State(progress: progress, expected: setup.expectedFiles)
    }

    private func with<T>(_ work: (inout State) -> T) -> T {
        condition.lock()
        defer { condition.unlock() }
        return work(&state)
    }

    /// How the scan stands now. Safe to ask from any thread.
    public var progress: ScanProgress {
        with { state in
            var progress = state.progress
            let now = Date()
            let paused = state.paused + (state.pausedSince.map { now.timeIntervalSince($0) } ?? 0)
            progress.elapsed = max(0, now.timeIntervalSince(progress.startedAt) - paused)
            progress.pause = state.pause
            progress.stopping = state.stopped
            if let expected = state.expected, expected > 0 {
                let fraction = min(0.99, Double(state.visited) / Double(expected))
                progress.fraction = fraction
                if fraction > 0.03, progress.elapsed > 5 {
                    progress.secondsLeft = progress.elapsed / fraction * (1 - fraction)
                }
            }
            return progress
        }
    }

    // MARK: Control

    private func change(_ change: (inout State) -> Void) {
        condition.lock()
        defer { condition.unlock() }
        change(&state)
        if state.pause != nil, state.pausedSince == nil {
            state.pausedSince = Date()
        } else if state.pause == nil, let since = state.pausedSince {
            state.paused += Date().timeIntervalSince(since)
            state.pausedSince = nil
        }
        condition.broadcast()
    }

    public func pause() { change { $0.asked = true } }
    /// Goes on, even in Low Power Mode or on a low battery.
    public func resume() {
        change { state in
            if !state.asked, state.system != nil { state.insisted = true }
            state.asked = false
        }
    }
    /// The Mac's own reason to wait, such as Low Power Mode; nil once it's gone.
    public func hold(_ reason: PauseReason?) { change { $0.system = reason } }
    public func stop() { change { $0.stopped = true } }

    /// Waits while paused. Returns false when the scan is stopped.
    private func mayContinue() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while state.pause != nil, !state.stopped { condition.wait() }
        return !state.stopped
    }

    // MARK: Running

    /// Runs the scan on its own thread, and calls `done` there when it ends.
    public func start(done: @escaping @Sendable (Result) -> Void) {
        let thread = Thread { [self] in done(run()) }
        thread.name = "Scan"
        thread.qualityOfService = .utility
        thread.stackSize = 1 << 20
        thread.start()
    }

    /// Runs the scan, on the calling thread.
    public func run() -> Result {
        // This thread's reading gives way to what the person is doing.
        setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_UTILITY)
        if setup.expectedFiles == nil { DispatchQueue.global(qos: .utility).async { [self] in count() } }
        for step in setup.plan.steps {
            guard mayContinue() else { break }
            with { $0.progress.step = step.step }
            let walker = TreeWalker(excluded: setup.excluded + step.skipping, browsers: setup.browsers)
            let remembers = step.step == .startupItems || step.step == .runningPrograms
            for root in step.roots {
                let finished = walker.walk(root) { path, info in
                    guard mayContinue() else { return false }
                    autoreleasepool { consider(path, info, remembering: remembers) }
                    return true
                }
                if !finished { break }
            }
        }
        inFlight.wait()
        cache.flush()
        return with { state in
            state.done = true
            let progress = state.progress
            var record = ScanRecord(id: setup.id, kind: setup.request.kind, deep: setup.request.deep,
                                    startedAt: progress.startedAt, finishedAt: Date(),
                                    outcome: state.stopped ? .stopped : .completed, checked: progress.checked,
                                    unchanged: progress.unchanged, tooLarge: state.tooLarge,
                                    unreadable: state.unreadable, threats: progress.threats)
            record.name = setup.request.name
            record.otherSystems = progress.otherSystems
            return Result(record: record, visited: state.visited)
        }
    }

    /// Counts what there is to go through, for as long as the scan does. It waits while the scan is paused.
    private func count() {
        var total = 0
        for step in setup.plan.steps {
            let walker = TreeWalker(excluded: setup.excluded + step.skipping, browsers: setup.browsers)
            for root in step.roots {
                let finished = walker.walk(root) { _, _ in
                    total += 1
                    // Looked at every so often: the lock is the scan's too.
                    return total % 256 != 0 || (mayContinue() && !with { $0.done })
                }
                if !finished { return }
            }
        }
        with { $0.expected = total }
    }

    private func consider(_ path: String, _ info: stat, remembering: Bool) {
        if let only = setup.only, !only(path, info) { return }
        let key = FileID(device: info.st_dev, inode: info.st_ino)
        if early.contains(key) { return }
        if remembering { early.insert(key) }
        with { $0.visited += 1 }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size > 5 else { return }
        let mark = passedOverMark(path)
        switch cache.verdict(ScanCache.Identity(info), keys: setup.keys, passing: mark) {
        case .clean: return with { $0.progress.unchanged += 1 }
        case .passedOver: return
        case .unknown: break
        }

        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        // One that's gone by now, moved to the Dog House as the scan went on perhaps, isn't one that couldn't be read.
        guard descriptor >= 0 else { return errno == ENOENT ? () : with { $0.unreadable += 1 } }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG else { return }
        let name = (path as NSString).lastPathComponent
        var checked = file
        let content = Self.wrapped(path, descriptor, opened.st_size)
        if let content {
            guard CacheEntry.isChecked(content, of: descriptor, types: setup.types, everyFileType: setup.everyFileType)
            else { return cache.markPassedOver(ScanCache.Identity(opened), as: mark) }
            guard content.count <= setup.maximumSize else { return with { $0.tooLarge += 1 } }
            guard let copy = CacheEntry.copy(content, of: descriptor) else { return with { $0.unreadable += 1 } }
            checked = copy
        } else {
            guard let kind = Self.kind(of: descriptor, size: opened.st_size, name: name, mode: opened.st_mode)
            else { return with { $0.unreadable += 1 } }
            guard kind.isChecked(types: setup.types, everyFileType: setup.everyFileType)
            else { return cache.markPassedOver(ScanCache.Identity(opened), as: mark) }
            guard opened.st_size <= setup.maximumSize else { return with { $0.tooLarge += 1 } }
        }

        slots.wait()
        inFlight.enter()
        with { $0.progress.current = path }
        let wraps = content != nil
        let pair = Answers { [self, checked] definitions, rules in
            finish(path: path, file: checked, wraps: wraps, identity: ScanCache.Identity(opened), definitions: definitions,
                   rules: rules)
            slots.signal()
            inFlight.leave()
        }
        checker.checkDefinitions(checked, name: name) { pair.take(definitions: $0) }
        checker.checkRules(checked) { pair.take(rules: $0) }
    }

    /// Whether a scan with these definition types would read through this file.
    public static func reads(_ path: String, types: Set<SignatureType>, everyFileType: Bool) -> Bool {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 5 else { return false }
        if let content = wrapped(path, descriptor, info.st_size) {
            return CacheEntry.isChecked(content, of: descriptor, types: types, everyFileType: everyFileType)
        }
        let kind = kind(of: descriptor, size: info.st_size, name: (path as NSString).lastPathComponent, mode: info.st_mode)
        return kind?.isChecked(types: types, everyFileType: everyFileType) ?? false
    }

    /// What a file that's of no kind this scan reads is remembered by. It holds for the same definition types and the
    /// same version of HealthyPaws, which between them decide the kinds read, and the same name, which can say what kind
    /// a file is. Nothing is passed over when every file type is scanned.
    private func passedOverMark(_ path: String) -> ScanCache.Keys {
        if setup.everyFileType { return [:] }
        var name: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8.reversed() {
            if byte == UInt8(ascii: "/") { break }
            name = (name ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return [passedKey: "\(setup.keys["app"] ?? "").\(String(name, radix: 16))"]
    }

    /// Where the content is, when the file is a browser's cache entry that wraps it: that's what's checked.
    private static func wrapped(_ path: String, _ descriptor: Int32, _ size: off_t) -> Range<Int64>? {
        CacheEntry.isWrapped(path) ? CacheEntry.content(of: descriptor, size: size) : nil
    }

    /// What an open file is. Nil when it can't be read.
    public static func kind(of descriptor: Int32, path: String) -> FileKind? {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        return kind(of: descriptor, size: info.st_size, name: (path as NSString).lastPathComponent, mode: info.st_mode)
    }

    /// Nil when the file can't be read.
    private static func kind(of descriptor: Int32, size: off_t, name: String, mode: mode_t) -> FileKind? {
        var head = [UInt8](repeating: 0, count: FileKind.headLength)
        let read = pread(descriptor, &head, head.count, 0)
        guard read >= 0 else { return nil }
        head.removeLast(head.count - read)
        var tail: [UInt8] = []
        if size >= 512 {
            tail = [UInt8](repeating: 0, count: 512)
            if pread(descriptor, &tail, 512, size - 512) != 512 { tail = [] }
        }
        return FileKind.of(name: name, head: head, tail: tail, executable: mode & 0o111 != 0)
    }

    /// Waits for both engines' answers about one file.
    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var definitions: ScanReply?
        private var rules: EngineScanReply?
        private var done: ((ScanReply, EngineScanReply) -> Void)?

        init(_ done: @escaping (ScanReply, EngineScanReply) -> Void) { self.done = done }

        func take(definitions: ScanReply) {
            lock.lock()
            self.definitions = definitions
            finishIfBoth()
        }

        func take(rules: EngineScanReply) {
            lock.lock()
            self.rules = rules
            finishIfBoth()
        }

        /// Called with the lock held; releases it.
        private func finishIfBoth() {
            guard let definitions, let rules, let done else { return lock.unlock() }
            self.done = nil
            lock.unlock()
            done(definitions, rules)
        }
    }

    /// What the engines made of a file.
    public struct Detection: Sendable, Equatable {
        public var name: String
        public var source: DetectionSource
        public var severity: Severity
        /// Who wrote the community rule.
        public var credit: String?
        /// The system it's malware for, when that isn't the Mac.
        public var system: OtherSystem?
    }

    /// What the two engines' answers about a file come to. What's certain comes first, Apple's rules and then the virus
    /// definitions; a community rule's match is only ever a suspicion. Whatever could harm this Mac comes before what
    /// couldn't. `kind` says what the file is: without it, nothing is taken for another system's. Nil when nothing
    /// matched.
    public static func detection(definitions: ScanReply, rules: EngineScanReply, kind: FileKind? = nil) -> Detection? {
        let elsewhere = kind.map { !OtherSystem.mayActOnMac($0) } ?? false
        let name = definitions.name ?? "Unnamed"
        func byDefinitions(_ severity: Severity) -> Detection {
            Detection(name: name, source: .definitions, severity: severity,
                      system: elsewhere ? OtherSystem.named(definition: name) : nil)
        }
        var found = rules.matches.filter { !$0.isCommunity }.map {
            Detection(name: Threats.appleName(rule: $0.rule, description: $0.description), source: .appleRules,
                      severity: .threat)
        }
        if definitions.verdict == .threat { found.append(byDefinitions(.threat)) }
        found += rules.matches.filter(\.isCommunity).map {
            Detection(name: $0.title ?? $0.rule, source: .communityRules, severity: .suspicious, credit: $0.author,
                      system: elsewhere ? OtherSystem.named(rule: $0.rule, space: $0.space) : nil)
        }
        if definitions.verdict == .suspicious { found.append(byDefinitions(.suspicious)) }
        return found.first { $0.system == nil } ?? found.first
    }

    private func finish(path: String, file: FileHandle, wraps: Bool, identity: ScanCache.Identity, definitions: ScanReply,
                        rules: EngineScanReply) {
        with { $0.progress.checked += 1 }
        let found = Self.detection(definitions: definitions, rules: rules, kind: Self.kind(of: file.fileDescriptor, path: path))
        guard let detection = found else {
            if definitions.verdict == .failed || rules.error != nil {
                with { $0.unreadable += 1 }
            } else {
                cache.markClean(identity, keys: setup.keys)
            }
            return
        }
        // Not looked for here. It isn't remembered as clean, so it's seen when the whole Mac is asked for.
        if detection.system != nil, let places = setup.otherSystemsIn, !places.holds(path) { return }
        // What's allowed is known by the file that's there, not by what a cache entry wraps.
        let hash = wraps ? FileHash.of(path: path) : FileHash.of(descriptor: file.fileDescriptor)
        if let hash, isAllowed(hash) { return }
        with { state in
            if detection.system == nil {
                state.progress.threats += 1
            } else {
                state.otherSystems += 1
                state.progress.otherSystems = state.otherSystems
            }
        }
        let download = Downloads.record(of: file.fileDescriptor)
        var finding = Finding(scanID: setup.id, path: path, name: detection.name, source: detection.source,
                              severity: detection.severity, date: Date(), size: identity.size,
                              appPath: Self.appBundle(holding: path), downloadedBy: download.app, downloadedFrom: download.from)
        finding.hash = hash
        finding.credit = detection.credit
        finding.system = detection.system
        self.found(finding)
    }

    /// The app that's moved to the Dog House with a file inside it. A folder only named like an app, such as a
    /// website's, isn't one: moving it would take everything in it.
    public static func appBundle(holding path: String) -> String? {
        guard let app = app(holding: path) else { return nil }
        // An iPhone or iPad app keeps its contents in a wrapper.
        return ["/Contents/Info.plist", "/Wrapper"].contains { FileManager.default.fileExists(atPath: app + $0) } ? app : nil
    }

    /// The outermost folder named like an app that a file is inside, if any: what's in it is waited for together.
    public static func app(holding path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let index = parts.dropLast().firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
        return parts[...index].joined(separator: "/")
    }
}
