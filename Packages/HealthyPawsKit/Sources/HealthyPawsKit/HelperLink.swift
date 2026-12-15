import Foundation
import PawsWire
import PuggleLink

// How the window and HealthyPaws Helper talk: one request each way, each a value below as JSON. The Helper's listener
// lets in only HealthyPaws' own app, checked by its code signature.

@objc(PawsHelperService) public protocol HelperService {
    /// Does what a `HelperCommand` asks, and replies with a `HelperReply`.
    func perform(_ command: Data, reply: @escaping @Sendable (Data) -> Void)
}

@objc(PawsHelperClient) public protocol HelperClient {
    /// A `HelperSnapshot`, as things change: about ten times a second during a scan.
    func changed(_ snapshot: Data)
}

public enum HelperCommand: Codable, Sendable, Equatable {
    /// The current snapshot, and from then on every change.
    case watch
    case startScan(ScanRequest)
    case pauseScan, resumeScan, stopScan
    case change(PawsSettings)
    case dogHouse
    case history
    case moveToDogHouse(findings: [UUID])
    case alwaysAllow(findings: [UUID])
    /// Closes the results without doing anything about what's left.
    case dismissResults
    case restore(items: [UUID], alwaysAllow: Bool)
    case delete(items: [UUID])
    case removeAllowed(ids: [Int64])
    case updateDefinitions
    /// The Mac health report, and a fresh look at everything it covers.
    case macHealth, checkHealth
    /// Takes back a permission left over from an app that's gone. Only once the person has said so.
    case removePermission(client: String, access: PrivacyGrant.Access)
    /// Switches off, switches on or removes the startup item with this `StartupEntry.id`, which the last look listed.
    /// Only once the person has asked.
    case changeStartup(id: String, change: StartupChange)
    /// How GuardDog, PMail and TidyPaws stand with HealthyPaws.
    case integrations
    /// Turns working with GuardDog, PMail or TidyPaws on or off, in both.
    case setIntegration(partner: LinkCaller, on: Bool)
    /// What GuardDog has seen the program of a finding do.
    case networkSummary(finding: UUID)
    /// Has GuardDog deny the programs of these findings every connection. Only once the person has asked for it.
    case cutOff(findings: [UUID])
    case checkForUpdates
    case clearHistory
    /// Closes the Helper, so the next connection opens it again: after an update, or after Full Disk Access is given.
    case quit
}

public struct AllowedItem: Codable, Sendable, Identifiable, Equatable {
    public var id: Int64
    public var path: String
    public var name: String
    public var date: Date

    public init(id: Int64, path: String, name: String, date: Date) {
        self.id = id
        self.path = path
        self.name = name
        self.date = date
    }
}

public struct HistoryPage: Codable, Sendable, Equatable {
    public var scans: [ScanRecord]
    public var findings: [Finding]
    public var allowed: [AllowedItem]

    public init(scans: [ScanRecord] = [], findings: [Finding] = [], allowed: [AllowedItem] = []) {
        self.scans = scans
        self.findings = findings
        self.allowed = allowed
    }
}

/// How things stand.
public struct HelperSnapshot: Codable, Sendable, Equatable {
    public var version: String
    public var hasFullDiskAccess: Bool
    public var settings: PawsSettings
    public var scan: ScanProgress?
    /// The scan that last ended, until its results are closed.
    public var result: ScanRecord?
    public var definitions: DefinitionsStatus
    public var lastSystemScan: Date?
    public var lastFullScan: Date?
    public var lastQuickScan: Date?
    /// Findings nothing has been done about.
    public var openFindings: [Finding]
    public var dogHouseCount: Int
    /// Goes up whenever History or the Dog House changes, so the window knows to read them again.
    public var revision: Int
    /// A newer version of HealthyPaws, if the last check found one.
    public var updateAvailable: String?
    // Optional, so a window can still read an older Helper's answer and have it opened again.
    public var protection: ProtectionStatus?
    /// The most pressing reminder: it colours the paw.
    public var urgency: Urgency?
    /// How the Mac health checks stand.
    public var macHealth: HealthSummary?
    /// The apps HealthyPaws is working with: those the person said yes to.
    public var workingWith: [LinkCaller]?

    public init(version: String = "", hasFullDiskAccess: Bool = false, settings: PawsSettings = PawsSettings(),
                scan: ScanProgress? = nil, result: ScanRecord? = nil, definitions: DefinitionsStatus = DefinitionsStatus(),
                lastSystemScan: Date? = nil, lastFullScan: Date? = nil, lastQuickScan: Date? = nil,
                openFindings: [Finding] = [],
                dogHouseCount: Int = 0, revision: Int = 0, updateAvailable: String? = nil) {
        self.version = version
        self.hasFullDiskAccess = hasFullDiskAccess
        self.settings = settings
        self.scan = scan
        self.result = result
        self.definitions = definitions
        self.lastSystemScan = lastSystemScan
        self.lastFullScan = lastFullScan
        self.lastQuickScan = lastQuickScan
        self.openFindings = openFindings
        self.dogHouseCount = dogHouseCount
        self.revision = revision
        self.updateAvailable = updateAvailable
    }
}

public struct HelperReply: Codable, Sendable {
    /// What went wrong, in words to show; nil when nothing did.
    public var error: String?
    public var snapshot: HelperSnapshot?
    public var dogHouse: [DogHouseItem]?
    public var history: HistoryPage?
    public var health: HealthReport?
    public var integrations: IntegrationsStatus?
    public var network: NetworkSummary?

    public init(error: String? = nil, snapshot: HelperSnapshot? = nil, dogHouse: [DogHouseItem]? = nil,
                history: HistoryPage? = nil, health: HealthReport? = nil, integrations: IntegrationsStatus? = nil,
                network: NetworkSummary? = nil) {
        self.error = error
        self.snapshot = snapshot
        self.dogHouse = dogHouse
        self.history = history
        self.health = health
        self.integrations = integrations
        self.network = network
    }
}

/// How GuardDog, PMail and TidyPaws stand with HealthyPaws.
public struct IntegrationsStatus: Codable, Sendable, Equatable {
    public var guardDogInstalled: Bool
    /// GuardDog answers HealthyPaws' questions: this version of it can work with HealthyPaws.
    public var guardDogLinked: Bool
    public var pMailInstalled: Bool
    /// This version of PMail can work with HealthyPaws.
    public var pMailLinked: Bool?
    /// When each last asked HealthyPaws to check something.
    public var guardDogAsked: Date?
    public var pMailAsked: Date?
    // Added since, so optional: a window can still read an older Helper's answer. Nil from a Helper that doesn't know of
    // TidyPaws, which can't work with it.
    public var tidyPawsInstalled: Bool?
    /// When TidyPaws last asked for a Quick Scan.
    public var tidyPawsAsked: Date?

    public init(guardDogInstalled: Bool = false, guardDogLinked: Bool = false, pMailInstalled: Bool = false,
                pMailLinked: Bool = false, guardDogAsked: Date? = nil, pMailAsked: Date? = nil,
                tidyPawsInstalled: Bool? = nil, tidyPawsAsked: Date? = nil) {
        self.guardDogInstalled = guardDogInstalled
        self.guardDogLinked = guardDogLinked
        self.pMailInstalled = pMailInstalled
        self.pMailLinked = pMailLinked
        self.guardDogAsked = guardDogAsked
        self.pMailAsked = pMailAsked
        self.tidyPawsInstalled = tidyPawsInstalled
        self.tidyPawsAsked = tidyPawsAsked
    }
}

/// How automatic protection stands.
public struct ProtectionStatus: Codable, Sendable, Equatable {
    public var isOn: Bool
    public var places: [WatchedPlace]
    public var browsers: [Browser]
    /// The last file it read, and when.
    public var lastChecked: String?
    public var lastCheckedAt: Date?

    public init(isOn: Bool = false, places: [WatchedPlace] = [], browsers: [Browser] = [], lastChecked: String? = nil,
                lastCheckedAt: Date? = nil) {
        self.isOn = isOn
        self.places = places
        self.browsers = browsers
        self.lastChecked = lastChecked
        self.lastCheckedAt = lastCheckedAt
    }
}

/// The names the window and the Helper find each other by.
public enum HelperNames {
    public static let machService = PawsIdentifiers.helper
    public static let launchAgent = "com.pugglesoft.HealthyPaws.Helper.plist"
    public static let urlScheme = "healthypaws"

    /// What a code signature must say for either end to listen to the other.
    public static func requirement(identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(PawsIdentifiers.team)\""
    }
}
