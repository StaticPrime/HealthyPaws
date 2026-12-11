import Foundation

/// One change the file system reported.
public struct FileEvent: Sendable, Equatable {
    public var path: String
    public var isFolder: Bool
    public var isRemoved: Bool
    /// Moved here, or given a new name.
    public var isRenamed: Bool
    /// Changes under this folder were missed: it has to be gone through.
    public var needsRescan: Bool

    public init(path: String, isFolder: Bool = false, isRemoved: Bool = false, isRenamed: Bool = false,
                needsRescan: Bool = false) {
        self.path = path
        self.isFolder = isFolder
        self.isRemoved = isRemoved
        self.isRenamed = isRenamed
        self.needsRescan = needsRescan
    }
}

/// Holds what changed until it has been left alone long enough to read. What's inside one app waits together, as the app
/// is copied or updated a file at a time. Safe to use from any thread.
public final class ChangeQueue: @unchecked Sendable {
    public struct Added: Sendable, Equatable {
        public var count = 0
        /// A download has started: the engines can be got ready for it.
        public var sawDownloadStarting = false
        /// Folders macOS lost track of changes in, and when its record of them was last whole.
        public var lost: [String] = []
        public var lostSince = Date.distantPast
    }

    private struct Waiting {
        var paths: Set<String>
        var first: Date
        var due: Date
    }

    /// A file that never stops changing is read after this long anyway.
    private static let longest: TimeInterval = 60
    /// Past this many files of one app, the app is gone through as a whole.
    private static let manyInOneApp = 100

    private let lock = NSLock()
    private var waiting: [String: Waiting] = [:]
    private var filter: ProtectionFilter
    /// When changes were last reported with none missed.
    private var whole: Date

    public init(filter: ProtectionFilter, now: Date = Date()) {
        self.filter = filter
        whole = now
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    /// What's watched or excluded has changed.
    public func use(_ filter: ProtectionFilter) { locked { self.filter = filter } }

    /// Nothing is missing up to this time: where a record of changes is picked up from.
    public func isWhole(at date: Date) { locked { whole = date } }

    /// Whether a file was written, made or moved here since then, give or take a minute. A copy keeps the original's
    /// date of change, but not the time macOS last altered the file's record, which is what this goes by.
    public static func changed(_ info: stat, since: Date) -> Bool {
        TimeInterval(info.st_ctimespec.tv_sec) >= since.timeIntervalSince1970 - 60
    }

    public func take(_ events: [FileEvent], now: Date = Date()) -> Added {
        let filter = locked { self.filter }
        var added = Added()
        for event in events where !event.isRemoved || event.isRenamed {
            let path = TreeWalker.usualPath(event.path)
            if ProtectionFilter.isPartialDownload(path) { added.sawDownloadStarting = true }
            guard !filter.isIgnored(path) else { continue }
            if event.needsRescan {
                added.lost.append(path)
                continue
            }
            var info = stat()
            // What's gone again, or only in iCloud, isn't there to read.
            guard lstat(path, &info) == 0, info.st_flags & 0x4000_0000 == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                // A folder that appeared whole, by being moved here, reports nothing about what's in it.
                guard event.isRenamed else { continue }
                add(path, delay: 2, now: now)
            } else {
                guard info.st_mode & S_IFMT == S_IFREG, filter.wants(path, info) else { continue }
                add(path, delay: filter.delay(for: path), now: now)
            }
            added.count += 1
        }
        locked {
            if added.lost.isEmpty { whole = now } else { added.lostSince = whole }
        }
        return added
    }

    /// Forgets what's waiting, as protection is turned off.
    public func removeAll() { locked { waiting = [:] } }

    /// Adds a file or folder to check.
    public func add(_ path: String, delay: TimeInterval, now: Date = Date()) {
        let key = ScanRun.app(holding: path) ?? path
        locked {
            var entry = waiting[key] ?? Waiting(paths: [], first: now, due: now)
            if entry.paths != [key] { entry.paths.insert(path) }
            if entry.paths.count > Self.manyInOneApp { entry.paths = [key] }
            entry.due = min(now + delay, entry.first + Self.longest)
            waiting[key] = entry
        }
    }

    /// What has been left alone long enough, up to about `limit` of them.
    public func ready(now: Date = Date(), limit: Int = 200) -> [String] {
        locked {
            var paths: [String] = []
            for (key, entry) in waiting.sorted(by: { $0.value.due < $1.value.due }) where entry.due <= now {
                paths += entry.paths.sorted()
                waiting[key] = nil
                if paths.count >= limit { break }
            }
            return paths
        }
    }

    public var nextDue: Date? { locked { waiting.values.map(\.due).min() } }
    public var isEmpty: Bool { locked { waiting.isEmpty } }
}
