import Foundation

/// Remembers which files were found clean, and by which definitions, so a scan only checks what has changed: the file,
/// or the definitions that apply to it. Safe to use from any thread.
public final class ScanCache: @unchecked Sendable {
    /// What tells one version of a file from another.
    public struct Identity: Sendable, Equatable {
        public var device: Int64
        public var inode: Int64
        public var size: Int64
        /// In nanoseconds.
        public var modified: Int64
        public var changed: Int64

        public init(device: Int64, inode: Int64, size: Int64, modified: Int64, changed: Int64) {
            self.device = device
            self.inode = inode
            self.size = size
            self.modified = modified
            self.changed = changed
        }

        public init(_ info: stat) {
            self.init(device: Int64(info.st_dev), inode: Int64(bitPattern: UInt64(info.st_ino)), size: Int64(info.st_size),
                      modified: Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec),
                      changed: Int64(info.st_ctimespec.tv_sec) * 1_000_000_000 + Int64(info.st_ctimespec.tv_nsec))
        }
    }

    /// The definitions a file is checked by, each with a value that changes when they do: `["mac": "9f3a…"]`.
    public typealias Keys = [String: String]

    private let database: SQLiteDatabase
    private let lock = NSLock()
    private var pending: [(Identity, Keys)] = []
    private let batch = 500

    public init(file: URL?) throws {
        database = try SQLiteDatabase(file: file)
        try database.execute("""
            CREATE TABLE IF NOT EXISTS files (device INTEGER NOT NULL, inode INTEGER NOT NULL, size INTEGER NOT NULL,
                modified INTEGER NOT NULL, changed INTEGER NOT NULL, keys TEXT NOT NULL, PRIMARY KEY (device, inode))
                WITHOUT ROWID
            """)
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    private static func text(_ keys: Keys) -> String {
        keys.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
    }

    private static func keys(_ text: String) -> Keys {
        var keys: Keys = [:]
        for pair in text.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { keys[String(parts[0])] = String(parts[1]) }
        }
        return keys
    }

    private func stored(_ identity: Identity) throws -> Keys? {
        var keys: Keys?
        try database.query("SELECT size, modified, changed, keys FROM files WHERE device = ? AND inode = ?",
                           [.integer(identity.device), .integer(identity.inode)]) { row in
            if row.integer(0) == identity.size, row.integer(1) == identity.modified, row.integer(2) == identity.changed {
                keys = Self.keys(row.text(3) ?? "")
            }
        }
        return keys
    }

    /// Whether this version of the file was found clean by every one of these definitions.
    public func isClean(_ identity: Identity, keys needed: Keys) -> Bool {
        locked {
            guard let known = try? stored(identity) else { return false }
            return needed.allSatisfy { known[$0.key] == $0.value }
        }
    }

    /// Remembers that the file is clean by these definitions. It's written with the rest, a batch at a time.
    public func markClean(_ identity: Identity, keys: Keys) {
        locked {
            pending.append((identity, keys))
            if pending.count >= batch { try? write() }
        }
    }

    /// Writes what hasn't been written yet.
    public func flush() {
        locked { try? write() }
    }

    private func write() throws {
        guard !pending.isEmpty else { return }
        let entries = pending
        pending = []
        try database.transaction {
            for (identity, keys) in entries {
                // The same version of the file keeps what other definitions found: a System Scan after a Full System
                // Scan leaves its Windows results in place.
                let merged = try stored(identity).map { $0.merging(keys) { _, new in new } } ?? keys
                try database.run("INSERT OR REPLACE INTO files VALUES (?, ?, ?, ?, ?, ?)",
                                 [.integer(identity.device), .integer(identity.inode), .integer(identity.size),
                                  .integer(identity.modified), .integer(identity.changed), .text(Self.text(merged))])
            }
        }
    }

    public func removeAll() {
        locked {
            pending = []
            try? database.run("DELETE FROM files")
        }
    }
}
