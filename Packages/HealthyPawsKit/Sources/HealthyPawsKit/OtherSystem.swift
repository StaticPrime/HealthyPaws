import Foundation
import PawsWire

/// A system other than the Mac. Malware for it alone can't harm this Mac, so HealthyPaws never moves it by itself: it
/// says which system it's for, and asks what to do.
public enum OtherSystem: String, Codable, Sendable, CaseIterable {
    case windows, android, linux, ios

    public var title: String {
        switch self {
        case .windows: "Windows"
        case .android: "Android"
        case .linux: "Linux and Unix"
        case .ios: "iPhone and iPad"
        }
    }

    /// Which of the definition types its malware belongs to.
    public var type: SignatureType {
        switch self {
        case .windows: .windows
        case .linux: .linux
        case .android, .ios: .mobile
        }
    }

    /// Whether a file of this kind could do something on a Mac, whatever the definition that matched it is named for:
    /// Mac programs and scripts, and the documents, web pages and email that people open on any system. Archives and
    /// disk images only carry what's in them.
    static func mayActOnMac(_ kind: FileKind) -> Bool {
        switch kind {
        case .program, .script, .installer, .settings, .document, .web, .email, .media, .testFile: true
        case .windows, .linux, .android, .archive, .diskImage, .other: false
        }
    }

    /// The system a virus definition is for, from the platform its name starts with, as in Win.Trojan.Agent. Nil for
    /// the Mac's, for those that name no system, and for the test definitions.
    static func named(definition name: String) -> OtherSystem? {
        guard !name.hasPrefix("Heuristics."), !name.localizedCaseInsensitiveContains("eicar") else { return nil }
        var parts = name.split(separator: ".")
        if parts.first == "PUA" { parts.removeFirst() }
        if parts.first == "BC" { parts.removeFirst() }
        guard parts.count > 1, parts[1] != "Test", SignatureType.type(of: name) != .mac else { return nil }
        return switch parts[0] {
        case "Win", "Dos", "Lnk", "W32S", "Vbs", "Ps", "Ps1": .windows
        case "Unix": .linux
        case "Andr": .android
        case "Ios": .ios
        default: nil
        }
    }

    /// The system a community rule is about, which its namespace says.
    static func named(rule: String, space: String?) -> OtherSystem? {
        switch space.flatMap(CommunityRules.type(ofSpace:)) {
        case .windows?: .windows
        case .linux?: .linux
        case .mobile?: rule.lowercased().split { !$0.isLetter }.contains { $0 == "ios" || $0 == "iphone" } ? .ios : .android
        default: nil
        }
    }
}

public extension [Finding] {
    /// Those that could harm this Mac.
    var threats: [Finding] { filter { $0.system == nil } }
    /// Those for other systems alone.
    var forOtherSystems: [Finding] { filter { $0.system != nil } }
}
