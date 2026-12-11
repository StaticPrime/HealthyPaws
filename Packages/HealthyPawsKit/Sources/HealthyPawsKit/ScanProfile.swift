import Foundation
import PawsWire

/// A scan someone has set up: what it goes through, what it checks for, and when.
public struct ScanProfile: Codable, Sendable, Equatable, Identifiable {
    public enum Target: String, Codable, Sendable, CaseIterable {
        /// The whole Mac and attached disks, as a System Scan.
        case wholeMac
        /// Where malware arrives, starts from and hides, as a Quick Scan.
        case highRisk
        /// The files, folders and disks chosen.
        case chosen
    }

    public var id: UUID
    public var name: String
    public var target: Target
    /// The files, folders and disks, when they're chosen.
    public var paths: [String]
    /// What's checked for besides Mac threats, which every scan checks for.
    public var types: Set<SignatureType>
    public var timing: ScanTiming

    public init(id: UUID = UUID(), name: String, target: Target = .chosen, paths: [String] = [],
                types: Set<SignatureType> = [], timing: ScanTiming = ScanTiming(isOn: false, every: .week)) {
        self.id = id
        self.name = name
        self.target = target
        self.paths = paths
        self.types = types
        self.timing = timing
    }

    /// A type this version doesn't know is left out rather than losing the settings.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        target = try values.decode(Target.self, forKey: .target)
        paths = try values.decodeIfPresent([String].self, forKey: .paths) ?? []
        let named = try values.decodeIfPresent([String].self, forKey: .types) ?? []
        types = Set(named.compactMap(SignatureType.init(rawValue:)).filter { $0 != .mac })
        timing = try values.decodeIfPresent(ScanTiming.self, forKey: .timing) ?? ScanTiming(isOn: false, every: .week)
    }
}
