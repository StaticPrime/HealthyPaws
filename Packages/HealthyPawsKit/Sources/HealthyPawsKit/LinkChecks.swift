import Foundation
import PawsWire
import PuggleLink

/// What HealthyPaws makes of what other apps tell and ask it.
public enum LinkChecks {
    /// The largest file checked, in a scan or for another app.
    public static let largestFile: Int64 = 500 * 1024 * 1024

    /// Why HealthyPaws won't do something for an app, given where the two stand; nil when it will. The `healthypaws`
    /// command only tries things out.
    public static func refusal(for caller: LinkCaller, consent: LinkConsent) -> String? {
        caller == .tool || consent.isOn == true ? nil : "Working with \(caller.name) is turned off in HealthyPaws."
    }

    /// An app, or a file that can be run: what GuardDog can say something about.
    public static func isProgram(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        if info.st_mode & S_IFMT == S_IFDIR { return path.lowercased().hasSuffix(".app") }
        return info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o111 != 0
    }

    /// What another app saw, as sentences to show beside a finding. Only so much is kept: it comes from outside.
    public static func sentences(_ evidence: [LinkEvidence], from caller: LinkCaller) -> [String] {
        evidence.prefix(5).compactMap { item in
            let detail = String(item.detail.filter { !$0.isNewline }.prefix(160)).trimmingCharacters(in: .whitespaces)
            guard !detail.isEmpty else { return nil }
            switch item.kind {
            case .blocklisted: return "\(caller.name) saw it try to reach \(detail), which is on a blocklist."
            case .other: return "\(caller.name) reported: \(detail)"
            }
        }
    }

    /// A suspicion counts for more about a program that has also been seen reaching a blocklisted place.
    public static func severity(_ severity: Severity, evidence: [LinkEvidence]) -> Severity {
        evidence.contains { $0.kind == .blocklisted } ? .threat : severity
    }

    /// Which of the definition types a threat belongs to.
    public static func type(of name: String, source: DetectionSource, system: OtherSystem? = nil) -> SignatureType {
        // ClamAV's own checks of an email's links aren't definitions, so their names start with no platform.
        if name.hasPrefix("Heuristics.Phishing.") { return .email }
        if let system { return system.type }
        return switch source {
        case .appleRules: .mac
        case .definitions: SignatureType.type(of: name) ?? .other
        case .communityRules, .startupItem: .mac
        }
    }

    public static func threat(name: String, source: DetectionSource, severity: Severity, system: OtherSystem? = nil,
                              path: String? = nil) -> LinkThreat {
        LinkThreat(name: name, type: type(of: name, source: source, system: system).rawValue,
                   isCertain: severity == .threat, reason: Threats.summary(name: name, source: source), path: path,
                   system: system?.rawValue)
    }

    public static func result(of threats: [LinkThreat]) -> LinkVerdict.Result {
        threats.isEmpty ? .clean : threats.contains(where: \.isCertain) ? .threat : .suspicious
    }
}
