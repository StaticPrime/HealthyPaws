// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

// How the community rules are kept, in a folder beside the definitions: a folder for each source, with a file of rules
// for each type and a record of the download, and the stalkerware list as a database ClamAV reads. The Updater writes
// them, and the Helper and the Scanner read them.

extension CommunityRules {
    /// A source as last fetched.
    public struct Record: Codable, Sendable, Equatable {
        public var fetched: Date
        /// What the server called that download, to ask only for a newer one.
        public var tag: String?
        public var counts: [String: Int]
        public var fingerprints: [String: String]

        var total: Int { counts.values.reduce(0, +) }
    }

    /// What all the sources hold, by type.
    public struct Summary: Codable, Sendable, Equatable {
        public var counts: [SignatureType.RawValue: Int]
        /// A value for each type that changes only when its rules do.
        public var fingerprints: [SignatureType.RawValue: String]
        /// When a source was last fetched.
        public var updated: Date?

        public var total: Int { counts.values.reduce(0, +) }

        public init(counts: [String: Int] = [:], fingerprints: [String: String] = [:], updated: Date? = nil) {
            self.counts = counts
            self.fingerprints = fingerprints
            self.updated = updated
        }
    }

    public struct Shrunk: LocalizedError {
        public var errorDescription: String? { "The download holds far less than the last one, so it wasn’t kept." }
    }

    /// The stalkerware list, as the Scanner loads it.
    public static func hashDatabase(in folder: URL) -> URL { folder.appendingPathComponent("stalkerware.hsb") }

    private static func directory(of source: Source, in folder: URL) -> URL {
        folder.appendingPathComponent(source.rawValue, isDirectory: true)
    }

    private static func fingerprint(_ texts: [String]) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for text in texts {
            for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0100_0000_01b3 }
        }
        return String(hash, radix: 16)
    }

    /// Each source is fetched once a day at most.
    public static let every: TimeInterval = 24 * 60 * 60

    /// Whether any source is more than a day old, or was never fetched.
    public static func isDue(in folder: URL, now: Date = Date()) -> Bool {
        Source.allCases.contains { source in
            record(of: source, in: folder).map { abs(now.timeIntervalSince($0.fetched)) >= every } ?? true
        }
    }

    public static func record(of source: Source, in folder: URL) -> Record? {
        (try? Data(contentsOf: directory(of: source, in: folder).appendingPathComponent("index.json")))
            .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    /// Puts a source's new rules in place of its old, all at once. Throws when there's far less than there was, which
    /// is more likely a page of apology than a real download.
    public static func save(_ contents: Contents, from source: Source, tag: String?, in folder: URL, date: Date = Date()) throws {
        let rules = Dictionary(grouping: contents.rules, by: \.type)
        var counts = rules.mapValues { $0.reduce(0) { $0 + count(in: $1.text) } }
        var texts = rules.mapValues { $0.map(\.text) }
        if !contents.hashes.isEmpty {
            counts[.mobile, default: 0] += contents.hashes.count
            texts[.mobile, default: []] += contents.hashes
        }
        let new = Record(fetched: date, tag: tag,
                         counts: Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) }),
                         fingerprints: Dictionary(uniqueKeysWithValues: texts.map { ($0.key.rawValue, fingerprint($0.value)) }))
        guard new.total > 0, new.total >= (record(of: source, in: folder)?.total ?? 0) / 2 else { throw Shrunk() }

        let files = FileManager.default
        let current = directory(of: source, in: folder)
        let staging = folder.appendingPathComponent(source.rawValue + ".new", isDirectory: true)
        try? files.removeItem(at: staging)
        defer { try? files.removeItem(at: staging) }
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        for (type, rules) in rules {
            try JSONEncoder().encode(rules).write(to: staging.appendingPathComponent(type.rawValue + ".json"))
        }
        try JSONEncoder().encode(new).write(to: staging.appendingPathComponent("index.json"))
        if !contents.hashes.isEmpty {
            try Data((contents.hashes.joined(separator: "\n") + "\n").utf8).write(to: hashDatabase(in: folder), options: .atomic)
        }
        let swapped = files.fileExists(atPath: current.path)
            ? renamex_np(staging.path, current.path, UInt32(RENAME_SWAP)) == 0
            : rename(staging.path, current.path) == 0
        guard swapped else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Notes that the server had nothing newer.
    public static func keep(_ source: Source, in folder: URL, date: Date = Date()) throws {
        guard var record = record(of: source, in: folder) else { return }
        record.fetched = date
        try JSONEncoder().encode(record).write(to: directory(of: source, in: folder).appendingPathComponent("index.json"),
                                               options: .atomic)
    }

    public static func summary(in folder: URL) -> Summary {
        var summary = Summary()
        for source in Source.allCases {
            guard let record = record(of: source, in: folder) else { continue }
            for (type, count) in record.counts { summary.counts[type, default: 0] += count }
            for (type, fingerprint) in record.fingerprints {
                summary.fingerprints[type, default: ""] += (summary.fingerprints[type] == nil ? "" : ".") + fingerprint
            }
            summary.updated = max(summary.updated ?? record.fetched, record.fetched)
        }
        return summary
    }

    /// The rules of these types, ready to compile: each namespace's, in order. A namespace says its type, as in
    /// community/mac/elastic/…, so a match can be set against the file it was made on.
    public static func load(_ types: [SignatureType], from folder: URL) -> [String: [String]] {
        var spaces: [String: [String]] = [:]
        for source in Source.allCases {
            for type in Set(types).sorted() {
                let file = directory(of: source, in: folder).appendingPathComponent(type.rawValue + ".json")
                guard let data = try? Data(contentsOf: file),
                      let rules = try? JSONDecoder().decode([Rule].self, from: data) else { continue }
                for rule in rules {
                    spaces[space + type.rawValue + "/" + rule.space.dropFirst(space.count), default: []].append(rule.text)
                }
            }
        }
        return spaces
    }
}
