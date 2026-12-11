import Foundation

/// What HealthyPaws keeps: past scans, what they found, what's always allowed, and what's in the Dog House. Safe to use
/// from any thread.
public final class PawsStore: @unchecked Sendable {
    private let database: SQLiteDatabase
    private let lock = NSLock()

    /// Opens (or makes) the records in a file, or in memory when `file` is nil, for tests.
    public init(file: URL?) throws {
        database = try SQLiteDatabase(file: file)
        try database.execute("""
            CREATE TABLE IF NOT EXISTS scans (id TEXT PRIMARY KEY, finished REAL NOT NULL, kind TEXT NOT NULL,
                outcome TEXT NOT NULL, record BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS findings (id TEXT PRIMARY KEY, path TEXT NOT NULL, name TEXT NOT NULL,
                state TEXT NOT NULL, date REAL NOT NULL, record BLOB NOT NULL);
            CREATE INDEX IF NOT EXISTS findings_path ON findings (path, name);
            CREATE TABLE IF NOT EXISTS allowed (id INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT NOT NULL,
                hash TEXT NOT NULL, name TEXT NOT NULL, date REAL NOT NULL);
            CREATE TABLE IF NOT EXISTS dog_house (id TEXT PRIMARY KEY, date REAL NOT NULL, record BLOB NOT NULL);
            CREATE TABLE IF NOT EXISTS restored (hash TEXT PRIMARY KEY, date REAL NOT NULL);
            """)
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    private func records<T: Decodable>(_ type: T.Type, _ sql: String, _ values: [SQLiteValue] = []) throws -> [T] {
        var found: [T] = []
        try database.query(sql, values) { row in
            if let data = row.blob(0), let value = try? JSONDecoder().decode(T.self, from: data) { found.append(value) }
        }
        return found
    }

    private func blob<T: Encodable>(_ value: T) throws -> SQLiteValue { .blob(try JSONEncoder().encode(value)) }

    // MARK: Scans

    public func save(_ scan: ScanRecord) throws {
        try locked {
            try database.run("INSERT OR REPLACE INTO scans VALUES (?, ?, ?, ?, ?)",
                             [.text(scan.id.uuidString), .real(scan.finishedAt.timeIntervalSince1970),
                              .text(scan.kind.rawValue), .text(scan.outcome.rawValue), try blob(scan)])
        }
    }

    public func scans(limit: Int = 200) throws -> [ScanRecord] {
        try locked { try records(ScanRecord.self, "SELECT record FROM scans ORDER BY finished DESC LIMIT ?", [.int(limit)]) }
    }

    /// When a scan of one of these kinds last finished. A stopped scan doesn't count.
    public func lastCompleted(_ kinds: [ScanKind]) throws -> ScanRecord? {
        let list = kinds.map { "'\($0.rawValue)'" }.joined(separator: ",")
        return try locked {
            try records(ScanRecord.self,
                        "SELECT record FROM scans WHERE outcome = 'completed' AND kind IN (\(list)) ORDER BY finished DESC LIMIT 1")
                .first
        }
    }

    // MARK: Findings

    /// Adds a finding, or brings the open one for the same file and name up to date. Returns the one kept.
    @discardableResult
    public func record(_ finding: Finding) throws -> Finding {
        try locked {
            var kept = finding
            let earlier = try records(Finding.self,
                                      "SELECT record FROM findings WHERE path = ? AND name = ? AND state = 'open'",
                                      [.text(finding.path), .text(finding.name)]).first
            if let earlier { kept.id = earlier.id }
            try write(kept)
            return kept
        }
    }

    public func update(_ finding: Finding) throws { try locked { try write(finding) } }

    private func write(_ finding: Finding) throws {
        try database.run("INSERT OR REPLACE INTO findings VALUES (?, ?, ?, ?, ?, ?)",
                         [.text(finding.id.uuidString), .text(finding.path), .text(finding.name),
                          .text(finding.state.rawValue), .real(finding.date.timeIntervalSince1970), try blob(finding)])
    }

    public func findings(ids: [UUID]) throws -> [Finding] {
        try locked {
            try ids.flatMap { try records(Finding.self, "SELECT record FROM findings WHERE id = ?", [.text($0.uuidString)]) }
        }
    }

    public func openFindings() throws -> [Finding] {
        try locked { try records(Finding.self, "SELECT record FROM findings WHERE state = 'open' ORDER BY date DESC") }
    }

    public func findings(limit: Int = 500) throws -> [Finding] {
        try locked { try records(Finding.self, "SELECT record FROM findings ORDER BY date DESC LIMIT ?", [.int(limit)]) }
    }

    /// Clears the past scans and what was done about their findings. What still needs doing stays.
    public func clearHistory() throws {
        try locked {
            try database.run("DELETE FROM findings WHERE state != 'open'")
            // The last scan of each kind stays, as Home and the reminders go by it.
            try database.run("""
                DELETE FROM scans WHERE id NOT IN (SELECT id FROM (SELECT id, MAX(finished) FROM scans
                    WHERE outcome = 'completed' GROUP BY kind))
                """)
        }
    }

    // MARK: Put back

    /// Remembers a file someone took out of the Dog House, so automatic protection doesn't put it straight back.
    public func rememberRestored(hash: String, date: Date) throws {
        try locked {
            try database.run("INSERT OR REPLACE INTO restored VALUES (?, ?)", [.text(hash), .real(date.timeIntervalSince1970)])
        }
    }

    public func wasRestored(hash: String) throws -> Bool {
        try locked { try database.integer("SELECT COUNT(*) FROM restored WHERE hash = ?", [.text(hash)]) > 0 }
    }

    /// A folder, such as an app, is known by which folder it is and where: one put in its place later is another.
    private func key(folder path: String) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return "folder:\(info.st_ino):\(path)"
    }

    /// Remembers a folder someone took out of the Dog House: anything in it could be flagged, not only what was.
    public func rememberRestored(folder path: String, date: Date) throws {
        if let key = key(folder: path) { try rememberRestored(hash: key, date: date) }
    }

    public func wasRestored(folder path: String) throws -> Bool {
        guard let key = key(folder: path) else { return false }
        return try wasRestored(hash: key)
    }

    // MARK: Always allowed

    public func allow(path: String, hash: String, name: String, date: Date) throws {
        try locked {
            try database.run("DELETE FROM allowed WHERE path = ? AND hash = ?", [.text(path), .text(hash)])
            try database.run("INSERT INTO allowed (path, hash, name, date) VALUES (?, ?, ?, ?)",
                             [.text(path), .text(hash), .text(name), .real(date.timeIntervalSince1970)])
        }
    }

    /// Whether this exact file was said to be fine, here or anywhere: it's known by what's in it.
    public func isAllowed(hash: String) throws -> Bool {
        try locked { try database.integer("SELECT COUNT(*) FROM allowed WHERE hash = ?", [.text(hash)]) > 0 }
    }

    public func allowed() throws -> [AllowedItem] {
        try locked {
            var found: [AllowedItem] = []
            try database.query("SELECT id, path, name, date FROM allowed ORDER BY date DESC") { row in
                found.append(AllowedItem(id: row.integer(0), path: row.text(1) ?? "", name: row.text(2) ?? "",
                                         date: Date(timeIntervalSince1970: row.real(3))))
            }
            return found
        }
    }

    public func removeAllowed(ids: [Int64]) throws {
        try locked { for id in ids { try database.run("DELETE FROM allowed WHERE id = ?", [.integer(id)]) } }
    }

    // MARK: The Dog House

    func saveDogHouse(_ entry: DogHouse.Entry) throws {
        try locked {
            try database.run("INSERT OR REPLACE INTO dog_house VALUES (?, ?, ?)",
                             [.text(entry.id.uuidString), .real(entry.date.timeIntervalSince1970), try blob(entry)])
        }
    }

    func dogHouseEntries() throws -> [DogHouse.Entry] {
        try locked { try records(DogHouse.Entry.self, "SELECT record FROM dog_house ORDER BY date DESC") }
    }

    func removeDogHouse(id: UUID) throws {
        try locked { try database.run("DELETE FROM dog_house WHERE id = ?", [.text(id.uuidString)]) }
    }

    public func dogHouseCount() throws -> Int {
        try locked { try database.integer("SELECT COUNT(*) FROM dog_house") }
    }
}
