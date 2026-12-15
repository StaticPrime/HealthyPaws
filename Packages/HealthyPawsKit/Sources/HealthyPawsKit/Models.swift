import Foundation
import PawsWire

/// A kind of scan. Each is also what History and Home call it.
public enum ScanKind: String, Codable, Sendable, CaseIterable {
    /// The places malware arrives, starts from and hides, for Mac threats: what automatic protection watches.
    case quick
    /// The whole Mac and every attached disk, for Mac threats and what else is chosen for it. Weekly unless set otherwise.
    case system
    /// The Deep Scan: the same, with its own definition types, which are all of them unless set otherwise. Monthly unless
    /// set otherwise. Records call it by the name it had first.
    case fullSystem
    /// The files and folders someone chose.
    case files
    /// A scan someone set up.
    case profile

    public var title: String {
        switch self {
        case .quick: "Quick Scan"
        case .system: "System Scan"
        case .fullSystem: "Deep Scan"
        case .files: "File Scan"
        case .profile: "Profile Scan"
        }
    }
}

public struct ScanRequest: Codable, Sendable, Equatable {
    public var kind: ScanKind
    /// The files and folders, for a scan of chosen files.
    public var paths: [String]
    /// For chosen files: with Deep Scan's types too. A Deep Scan always is.
    public var deep: Bool
    /// For a scan someone set up: which one, and what they called it, which the Helper fills in.
    public var profile: UUID?
    public var name: String?

    public init(kind: ScanKind, paths: [String] = [], deep: Bool = false, profile: UUID? = nil) {
        self.kind = kind
        self.paths = paths
        self.deep = kind == .fullSystem || kind == .files && deep
        self.profile = profile
    }
}

/// Where a scan has got to, in the order it goes.
public enum ScanStep: String, Codable, Sendable, CaseIterable {
    case definitions, startupItems, runningPrograms, applications, browsers, files, disks

    public var title: String {
        switch self {
        case .definitions: "Definitions"
        case .startupItems: "Startup items"
        case .runningPrograms: "Running programs"
        case .applications: "Applications"
        case .browsers: "Web browsers"
        case .files: "Your files"
        case .disks: "Attached disks"
        }
    }
}

public struct ScanProgress: Codable, Sendable, Equatable {
    public var id: UUID
    public var kind: ScanKind
    public var deep: Bool
    /// The profile's name, for a scan someone set up.
    public var name: String?
    public var steps: [ScanStep]
    public var step: ScanStep
    /// The file being checked, as it's shown.
    public var current: String
    /// What's going on when it isn't checking a file, such as loading the definitions.
    public var note: String?
    /// Stop has been asked for, and the last files are being finished.
    public var stopping = false
    /// Files checked against the definitions.
    public var checked: Int
    /// Files left as they were last found, because neither they nor the definitions have changed.
    public var unchanged: Int
    public var threats: Int
    /// Finds of malware for other systems, which aren't counted as threats. Nil is none.
    public var otherSystems: Int?
    public var startedAt: Date
    /// Time spent scanning, without the pauses.
    public var elapsed: TimeInterval
    /// How far it is, from 0 to 1, estimated from the last scan of its kind. Nil when there's nothing to go by.
    public var fraction: Double?
    public var secondsLeft: TimeInterval?
    /// Why it's paused; nil while it runs.
    public var pause: PauseReason?

    public init(id: UUID, kind: ScanKind, deep: Bool, steps: [ScanStep], startedAt: Date) {
        self.id = id
        self.kind = kind
        self.deep = deep
        self.steps = steps
        self.step = .definitions
        self.current = ""
        self.checked = 0
        self.unchanged = 0
        self.threats = 0
        self.startedAt = startedAt
        self.elapsed = 0
    }
}

public enum PauseReason: String, Codable, Sendable {
    case asked, lowPowerMode, lowBattery, hot

    public var title: String {
        switch self {
        case .asked: "Paused"
        case .lowPowerMode: "Paused while Low Power Mode is on"
        case .lowBattery: "Paused until the battery has charged a little"
        case .hot: "Paused while your Mac cools down"
        }
    }
}

/// What found a detection.
public enum DetectionSource: String, Codable, Sendable {
    case appleRules, definitions, communityRules
    /// Removed from what starts by itself, in Mac Health.
    case startupItem

    public var title: String {
        switch self {
        case .appleRules: "Apple’s malware rules"
        case .definitions: "Virus definitions"
        case .communityRules: "Community rules"
        case .startupItem: "Mac Health"
        }
    }
}

public enum Severity: String, Codable, Sendable, Comparable {
    case suspicious, threat

    public static func < (left: Severity, right: Severity) -> Bool { left == .suspicious && right == .threat }
}

public enum FindingState: String, Codable, Sendable {
    case open, quarantined, allowed, restored, deleted
    /// The file was moved or removed by something else.
    case gone
}

/// Something a scan found.
public struct Finding: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var scanID: UUID
    public var path: String
    /// The definition or rule that matched.
    public var name: String
    public var source: DetectionSource
    public var severity: Severity
    public var state: FindingState
    public var date: Date
    public var size: Int64
    /// The app the file is part of, when it's inside one: the whole app is what moves to the Dog House.
    public var appPath: String?
    /// The app that downloaded it, and where from, as macOS recorded them.
    public var downloadedBy: String?
    public var downloadedFrom: String?
    /// Found by automatic protection, as the file changed. Nil in older records.
    public var automatic: Bool?
    /// The SHA-256 of the file as it was checked, so what has since replaced it isn't taken for it.
    public var hash: String?
    /// What another app saw of the program, in sentences to show. Nil when none reported it.
    public var evidence: [String]?
    /// Who wrote the community rule that matched, as its licence asks to be said.
    public var credit: String?
    /// The system it's malware for, when that isn't the Mac: it can't harm this one.
    public var system: OtherSystem?

    public init(id: UUID = UUID(), scanID: UUID, path: String, name: String, source: DetectionSource,
                severity: Severity = .threat, state: FindingState = .open, date: Date, size: Int64 = 0,
                appPath: String? = nil, downloadedBy: String? = nil, downloadedFrom: String? = nil) {
        self.id = id
        self.scanID = scanID
        self.path = path
        self.name = name
        self.source = source
        self.severity = severity
        self.state = state
        self.date = date
        self.size = size
        self.appPath = appPath
        self.downloadedBy = downloadedBy
        self.downloadedFrom = downloadedFrom
    }

    public var fileName: String { (path as NSString).lastPathComponent }
}

public enum ScanOutcome: String, Codable, Sendable {
    case completed, stopped, failed
}

/// A scan that has ended, as History keeps it.
public struct ScanRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var kind: ScanKind
    public var deep: Bool
    public var startedAt: Date
    public var finishedAt: Date
    public var outcome: ScanOutcome
    public var checked: Int
    public var unchanged: Int
    /// Files too large to check.
    public var tooLarge: Int
    /// Files that couldn't be opened or checked.
    public var unreadable: Int
    public var threats: Int
    /// Finds of malware for other systems, which aren't counted as threats. Nil is none.
    public var otherSystems: Int?
    /// Why it failed.
    public var message: String?
    /// The profile's name, for a scan someone set up.
    public var name: String?

    public init(id: UUID, kind: ScanKind, deep: Bool, startedAt: Date, finishedAt: Date, outcome: ScanOutcome,
                checked: Int = 0, unchanged: Int = 0, tooLarge: Int = 0, unreadable: Int = 0, threats: Int = 0,
                message: String? = nil) {
        self.id = id
        self.kind = kind
        self.deep = deep
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.outcome = outcome
        self.checked = checked
        self.unchanged = unchanged
        self.tooLarge = tooLarge
        self.unreadable = unreadable
        self.threats = threats
        self.message = message
    }
}

public struct DogHouseItem: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var originalPath: String
    /// What it was flagged as.
    public var name: String
    public var source: DetectionSource
    public var date: Date
    public var size: Int64
    public var isFolder: Bool
    /// Moving it back or deleting it needs an administrator.
    public var needsAdministrator: Bool

    public init(id: UUID, originalPath: String, name: String, source: DetectionSource, date: Date, size: Int64,
                isFolder: Bool, needsAdministrator: Bool) {
        self.id = id
        self.originalPath = originalPath
        self.name = name
        self.source = source
        self.date = date
        self.size = size
        self.isFolder = isFolder
        self.needsAdministrator = needsAdministrator
    }

    public var fileName: String { (originalPath as NSString).lastPathComponent }
}

extension ScanRecord {
    /// What History and Home call it.
    public var title: String { name ?? (kind == .files && deep ? "Deep \(kind.title)" : kind.title) }
}

extension ScanProgress {
    public var title: String { name ?? (kind == .files && deep ? "Deep \(kind.title)" : kind.title) }
}

/// What the definitions are, for Home and Settings.
public struct DefinitionsStatus: Codable, Sendable, Equatable {
    public var versions: DefinitionVersions?
    public var counts: [String: Int]
    public var appleVersion: String?
    public var appleRules: Int
    /// How many community rules and fingerprints there are, of every type, and when they were last fetched. Nil while
    /// they're off, and until they've been fetched.
    public var communityRules: Int?
    public var communityUpdated: Date?
    /// The same rules and fingerprints, by type.
    public var communityCounts: [String: Int]?
    public var lastChecked: Date?
    /// When the databases last changed.
    public var lastUpdated: Date?
    /// When a check last got an answer, whether or not there was anything new.
    public var lastSucceeded: Date?
    public var isUpdating: Bool
    /// Why the last check failed; nil when it didn't.
    public var error: String?

    public init(versions: DefinitionVersions? = nil, counts: [String: Int] = [:], appleVersion: String? = nil,
                appleRules: Int = 0, lastChecked: Date? = nil, lastUpdated: Date? = nil, isUpdating: Bool = false,
                error: String? = nil) {
        self.versions = versions
        self.counts = counts
        self.appleVersion = appleVersion
        self.appleRules = appleRules
        self.lastChecked = lastChecked
        self.lastUpdated = lastUpdated
        self.isUpdating = isUpdating
        self.error = error
    }

    /// Whether there are virus definitions to scan with yet.
    public var isReady: Bool { versions != nil }

    /// How many definitions of a type there are in all that's checked: the virus definitions, Apple's rules with the
    /// Mac's, and the community's while they're on. Nil until the virus definitions are counted.
    public func count(of type: SignatureType) -> Int? {
        counts[type.rawValue].map { $0 + (type == .mac ? appleRules : 0) + (communityCounts?[type.rawValue] ?? 0) }
    }

    /// Definitions are fetched once a day at most, Cisco's and the community's alike.
    public static let checkEvery: TimeInterval = 24 * 60 * 60
    /// While any are more than a day old, another try every few hours.
    public static let retryEvery: TimeInterval = 4 * 60 * 60

    /// Whether the definitions' server answered so lately that it isn't to be asked again yet. A check that failed
    /// doesn't count, and with no definitions there's always reason to ask.
    public func isFresh(now: Date = Date()) -> Bool {
        guard isReady, let lastSucceeded else { return false }
        return abs(now.timeIntervalSince(lastSucceeded)) < Self.checkEvery
    }
}
