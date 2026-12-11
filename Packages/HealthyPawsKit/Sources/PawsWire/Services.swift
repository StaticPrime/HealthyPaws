// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

// What the Helper asks of the Scanner and the Updater. Only open files and plain messages cross over, as LICENSING.md
// requires: each message is one of the values below, as JSON.

@objc(PawsScannerService) public protocol ScannerService {
    /// Loads the definitions a `LoadRequest` names, unless they're loaded already. Replies with a `LoadReply`.
    func load(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
    /// Checks one open file. `name` is its file name, a hint to what kind of file it is. Replies with a `ScanReply`.
    func scan(_ file: FileHandle, name: String, reply: @escaping @Sendable (Data) -> Void)
}

@objc(PawsUpdaterService) public protocol UpdaterService {
    /// Gets Cisco's newest databases, and swaps them in if they load, then, when `community` is asked for, the community
    /// rules that are a day old. Replies with an `UpdateReply`.
    func update(community: Bool, reply: @escaping @Sendable (Data) -> Void)
    /// Gets the community rules alone, those that are a day old or not there at all.
    func communityRules(reply: @escaping @Sendable () -> Void)
}

public enum Wire {
    public static func encode<T: Encodable>(_ value: T) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? { try? JSONDecoder().decode(type, from: data) }
}

public struct DefinitionVersions: Codable, Sendable, Equatable {
    public var daily: Int
    public var main: Int
    public var bytecode: Int
    /// When Cisco built the daily database.
    public var built: Date?

    public init(daily: Int, main: Int, bytecode: Int, built: Date? = nil) {
        self.daily = daily
        self.main = main
        self.bytecode = bytecode
        self.built = built
    }
}

/// What a set of databases holds, by type.
public struct DefinitionSummary: Codable, Sendable, Equatable {
    public var versions: DefinitionVersions
    /// How many definitions each type has, loaded or not.
    public var counts: [SignatureType.RawValue: Int]
    /// A value for each type that changes only when that type's definitions do, so unchanged files needn't be checked
    /// again because another platform's definitions changed.
    public var fingerprints: [SignatureType.RawValue: String]

    public init(versions: DefinitionVersions, counts: [String: Int], fingerprints: [String: String]) {
        self.versions = versions
        self.counts = counts
        self.fingerprints = fingerprints
    }
}

public struct LoadRequest: Codable, Sendable, Equatable {
    public var types: [SignatureType]
    /// Whether the community's stalkerware list is loaded with them.
    public var community: Bool
    public init(types: [SignatureType], community: Bool) {
        self.types = types
        self.community = community
    }
}

public struct LoadReply: Codable, Sendable {
    public var summary: DefinitionSummary?
    public var loaded: Int
    /// Why it couldn't load; nil when it did.
    public var error: String?

    public init(summary: DefinitionSummary? = nil, loaded: Int = 0, error: String? = nil) {
        self.summary = summary
        self.loaded = loaded
        self.error = error
    }
}

public struct ScanReply: Codable, Sendable, Equatable {
    public enum Verdict: String, Codable, Sendable {
        case clean
        /// A definition matched.
        case threat
        /// Something about the file is suspicious, without a definition naming it.
        case suspicious
        /// The file couldn't be checked.
        case failed
    }

    public var verdict: Verdict
    /// The definition that matched.
    public var name: String?
    public var error: String?

    public init(_ verdict: Verdict, name: String? = nil, error: String? = nil) {
        self.verdict = verdict
        self.name = name
        self.error = error
    }
}

public struct UpdateReply: Codable, Sendable {
    public enum Outcome: String, Codable, Sendable {
        case updated, upToDate, failed
        /// Cisco's servers asked for no more requests for now.
        case slowDown
    }

    public var outcome: Outcome
    public var message: String?
    /// What the databases hold now. Nil when nothing could be read.
    public var summary: DefinitionSummary?
    public var versions: DefinitionVersions?

    public init(_ outcome: Outcome, message: String? = nil, summary: DefinitionSummary? = nil,
                versions: DefinitionVersions? = nil) {
        self.outcome = outcome
        self.message = message
        self.summary = summary
        self.versions = versions
    }
}
