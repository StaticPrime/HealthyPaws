import Foundation
import PawsWire
import PuggleLink

/// What people can change. The Helper keeps them; the window reads and changes them through it.
public struct PawsSettings: Codable, Sendable, Equatable {
    /// Whether HealthyPaws Helper stays open from login.
    public var startAtLogin = true
    public var showsMenuBarIcon = true
    /// What the System Scan and the Deep Scan check for besides Mac threats, which every scan checks for. A Quick Scan
    /// checks for nothing else.
    public var systemTypes: Set<SignatureType> = []
    public var deepTypes: Set<SignatureType> = Set(SignatureType.deepChoices)
    /// What checks what GuardDog and PMail send, besides what each always includes.
    public var guardDogTypes: Set<SignatureType> = Set(SignatureType.deepChoices)
    public var pMailTypes: Set<SignatureType> = Set(SignatureType.deepChoices)
    public var systemTiming = ScanTiming(every: .week)
    public var deepTiming = ScanTiming(every: .month)
    /// Scans someone set up.
    public var profiles: [ScanProfile] = []
    public var scansNetworkDisks = false
    /// Photos, video, music and other files that can't carry Mac threats too.
    public var scansEveryFileType = false
    /// Files and folders never checked.
    public var exclusions: [String] = []
    /// 0 keeps what's in the Dog House until it's deleted.
    public var emptiesDogHouseAfterDays = 0

    public static let dogHouseChoices = [0, 30, 90]

    /// Whether what changes in the watched places is checked as it changes.
    public var protectsAutomatically = true
    /// Whether new files are checked with Deep Scan's types too.
    public var protectionIsDeep = false
    /// Folders watched besides HealthyPaws' own.
    public var watchedFolders: [String] = []
    public var remindsWithNotifications = true
    public var remindsWithPopUps = true

    public init() {}

    /// Settings from an older or newer version keep what they have, and the rest are as new.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        startAtLogin = try values.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? startAtLogin
        showsMenuBarIcon = try values.decodeIfPresent(Bool.self, forKey: .showsMenuBarIcon) ?? showsMenuBarIcon
        func types(_ key: CodingKeys) throws -> Set<SignatureType>? {
            try values.decodeIfPresent([String].self, forKey: key).map {
                Set($0.compactMap(SignatureType.init(rawValue:)).filter { $0 != .mac })
            }
        }
        systemTypes = try types(.systemTypes) ?? systemTypes
        deepTypes = try types(.deepTypes) ?? deepTypes
        guardDogTypes = try types(.guardDogTypes) ?? guardDogTypes
        pMailTypes = try types(.pMailTypes) ?? pMailTypes
        systemTiming = try values.decodeIfPresent(ScanTiming.self, forKey: .systemTiming) ?? systemTiming
        deepTiming = try values.decodeIfPresent(ScanTiming.self, forKey: .deepTiming) ?? deepTiming
        profiles = try values.decodeIfPresent([ScanProfile].self, forKey: .profiles) ?? profiles
        scansNetworkDisks = try values.decodeIfPresent(Bool.self, forKey: .scansNetworkDisks) ?? scansNetworkDisks
        scansEveryFileType = try values.decodeIfPresent(Bool.self, forKey: .scansEveryFileType) ?? scansEveryFileType
        exclusions = try values.decodeIfPresent([String].self, forKey: .exclusions) ?? exclusions
        emptiesDogHouseAfterDays = try values.decodeIfPresent(Int.self, forKey: .emptiesDogHouseAfterDays)
            ?? emptiesDogHouseAfterDays
        func flag(_ key: CodingKeys, _ usual: Bool) throws -> Bool { try values.decodeIfPresent(Bool.self, forKey: key) ?? usual }
        protectsAutomatically = try flag(.protectsAutomatically, protectsAutomatically)
        protectionIsDeep = try flag(.protectionIsDeep, protectionIsDeep)
        watchedFolders = try values.decodeIfPresent([String].self, forKey: .watchedFolders) ?? watchedFolders
        remindsWithNotifications = try flag(.remindsWithNotifications, remindsWithNotifications)
        remindsWithPopUps = try flag(.remindsWithPopUps, remindsWithPopUps)
    }

    /// The definition types for automatic protection and chosen files: Mac, and Deep Scan's choices for a deep check.
    public func types(deep: Bool) -> [SignatureType] {
        deep ? Self.withMac(deepTypes) : [.mac]
    }

    /// The types a check for another app always includes: Mac threats, and for PMail the scams that arrive by email.
    public static func always(for caller: LinkCaller) -> Set<SignatureType> {
        caller == .pMail ? [.mac, .email] : [.mac]
    }

    /// What an email checked for phishing is checked with: the definitions of scams that arrive by email, and Mac threats
    /// as everywhere. ClamAV's own checks for links that don't go where they say come with any of them.
    public static let phishingTypes: [SignatureType] = [.mac, .email]

    /// The definition types that check a file another app sends, for what it's checked for.
    public func types(for caller: LinkCaller, purpose: LinkPurpose) -> [SignatureType] {
        purpose == .phishing ? Self.phishingTypes : types(for: caller)
    }

    /// The definition types that check what another app sends. The `healthypaws` command tries them all.
    public func types(for caller: LinkCaller) -> [SignatureType] {
        let chosen = switch caller {
        case .guardDog: guardDogTypes
        case .pMail: pMailTypes
        case .tool: Set(SignatureType.deepChoices)
        }
        return Self.withMac(chosen.union(Self.always(for: caller)))
    }

    /// The definition types a scan loads.
    public func types(for request: ScanRequest) -> [SignatureType] {
        switch request.kind {
        case .quick: [.mac]
        case .system: Self.withMac(systemTypes)
        case .fullSystem: Self.withMac(deepTypes)
        case .files: types(deep: request.deep)
        case .profile: Self.withMac(profile(request.profile)?.types ?? [])
        }
    }

    public func profile(_ id: UUID?) -> ScanProfile? { profiles.first { $0.id == id } }

    private static func withMac(_ types: Set<SignatureType>) -> [SignatureType] {
        ([.mac] + types.filter { $0 != .mac }).sorted()
    }
}
