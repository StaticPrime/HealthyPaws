// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Which of HealthyPaws' definition types each of the virus definitions belongs to, from the platform its name starts
/// with. Standard scans use `mac` alone; Deep scans add the ones chosen in Settings.
public enum SignatureType: String, CaseIterable, Codable, Sendable, Comparable {
    case mac, windows, documents, linux, web, mobile, email, media, other

    /// What Deep Scan can add to Mac threats, which are always checked.
    public static let deepChoices: [SignatureType] = allCases.filter { $0 != .mac }

    public static func < (left: SignatureType, right: SignatureType) -> Bool {
        allCases.firstIndex(of: left)! < allCases.firstIndex(of: right)!
    }

    private static let platforms: [SignatureType: [String]] = [
        // Mac and cross-platform definitions (Python and plain-text scripts run anywhere).
        .mac: ["Osx", "Macos", "Multios", "Py", "Txt"],
        .windows: ["Win", "Dos", "Lnk", "W32S", "Vbs", "Ps", "Ps1"],
        .documents: ["Doc", "Xls", "Ppt", "Pdf", "Rtf", "Hwp", "Ooxml", "Ole2", "Onenote", "Xml"],
        .linux: ["Unix"],
        .web: ["Html", "Js", "Php", "Asp", "Css", "Java", "Swf", "Svg"],
        .mobile: ["Andr", "Ios"],
        .email: ["Email", "Phishing", "Phishtank", "Phish"],
        .media: ["Img", "Gif", "Emf", "Midi", "Archive", "Embedded", "Tif", "Ttf", "Mp4"],
    ]
    private static let byPlatform: [String: SignatureType] = Dictionary(
        uniqueKeysWithValues: platforms.flatMap { type, names in names.map { ($0, type) } })
    /// Loaded whatever is chosen: the test definitions, which the self-tests use.
    private static let always: Set<String> = ["Eicar", "Eicar-Signature", "Eicar-Test-Signature", "Clamav"]

    /// The type of a definition, or nil for the few that are always loaded. It's asked once for each of several million
    /// names as the databases load, so it works on the C string.
    public static func type(ofName name: UnsafePointer<CChar>) -> SignatureType? {
        var start = name
        if strncmp(start, "PUA.", 4) == 0 { start += 4 }       // potentially unwanted apps, loaded only when asked for
        if strncmp(start, "BC.", 3) == 0 { start += 3 }
        let length = strcspn(start, ".")
        let platform = String(decoding: UnsafeRawBufferPointer(start: start, count: length), as: UTF8.self)
        if always.contains(platform) { return nil }
        if mentionsMac(name) { return .mac }                    // e.g. Unix.Malware.Macos-…
        return byPlatform[platform] ?? .other
    }

    public static func type(of name: String) -> SignatureType? { name.withCString { type(ofName: $0) } }

    /// The same, for something ClamAV is loading as `kind`. Its lists of the sites that phishing imitates (and of ones
    /// that are fine) are read as "phishing": they name sites, not platforms, and the phishing check needs them.
    public static func type(ofName name: UnsafePointer<CChar>, loadedAs kind: UnsafePointer<CChar>) -> SignatureType? {
        strcmp(kind, "phishing") == 0 ? .email : type(ofName: name)
    }

    private static func mentionsMac(_ name: UnsafePointer<CChar>) -> Bool {
        for word in ["macos", "osx"] {
            var from = name
            while let hit = strcasestr(from, word) {
                let at = UnsafePointer<CChar>(hit)
                if at == name || [46, 45, 95].contains((at - 1).pointee) { return true }   // after . - _
                from = at + 1
            }
        }
        return false
    }
}
