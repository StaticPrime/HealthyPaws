// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Which of HealthyPaws' definition types each ClamAV signature belongs to, from the platform its name starts with.
enum SignatureType: String, CaseIterable {
    case mac, windows, android, ios, linux, documents, web, email, media, other
}

enum SignatureTypes {
    private static let platforms: [SignatureType: [String]] = [
        // The Standard scan: Mac and cross-platform signatures (Python and plain-text scripts run anywhere).
        .mac: ["Osx", "Macos", "Multios", "Py", "Txt"],
        .windows: ["Win", "Dos", "Lnk", "W32S", "Vbs", "Ps", "Ps1"],
        .android: ["Andr"],
        .ios: ["Ios"],
        .linux: ["Unix"],
        .documents: ["Doc", "Xls", "Ppt", "Pdf", "Rtf", "Hwp", "Ooxml", "Ole2", "Onenote", "Xml"],
        .web: ["Html", "Js", "Php", "Asp", "Css", "Java", "Swf", "Svg"],
        .email: ["Email", "Phishing", "Phishtank", "Phish"],
        .media: ["Img", "Gif", "Emf", "Midi", "Archive", "Embedded", "Tif", "Ttf", "Mp4"],
    ]
    private static let byPlatform: [String: SignatureType] = Dictionary(
        uniqueKeysWithValues: platforms.flatMap { type, names in names.map { ($0, type) } })
    /// Loaded whatever is chosen: the test signature, which the self-tests use.
    private static let always: Set<String> = ["Eicar", "Eicar-Test-Signature", "Clamav"]

    /// The type of a signature, or nil for the few that are always loaded.
    static func type(ofName name: UnsafePointer<CChar>) -> SignatureType? {
        var start = name
        if strncmp(start, "PUA.", 4) == 0 { start += 4 }       // loaded only when potentially unwanted apps are on
        if strncmp(start, "BC.", 3) == 0 { start += 3 }
        let length = strcspn(start, ".")
        let platform = String(decoding: UnsafeRawBufferPointer(start: start, count: length), as: UTF8.self)
        if always.contains(platform) { return nil }
        if mentionsMac(name) { return .mac }                    // e.g. Unix.Malware.Macos-…
        return byPlatform[platform] ?? .other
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

/// Loads ClamAV's signed databases into an engine, keeping only the chosen types' signatures.
final class DefinitionLoader {
    private let keep: Set<SignatureType>
    private(set) var skipped = 0

    init(keep: Set<SignatureType>) { self.keep = keep }

    /// Loads `folder` into `engine`. The caller compiles the engine afterwards.
    func load(_ folder: String, into engine: OpaquePointer, signatures: inout UInt32) -> cl_error_t {
        cl_engine_set_clcb_sigload(engine, { _, name, _, context in
            guard let name, let context else { return 0 }
            let loader = Unmanaged<DefinitionLoader>.fromOpaque(context).takeUnretainedValue()
            guard let type = SignatureTypes.type(ofName: name), !loader.keep.contains(type) else { return 0 }
            loader.skipped += 1
            return 1
        }, Unmanaged.passUnretained(self).toOpaque())
        defer { cl_engine_set_clcb_sigload(engine, nil, nil) }
        // daily first: it carries the ignore list that main's signatures are checked against.
        for database in ["daily", "main"] {
            let error = load(database, from: folder, into: engine, signatures: &signatures)
            if error != CL_SUCCESS { return error }
        }
        // Bytecode is loaded whole. Each program carries its own trigger signature, and ClamAV rejects the database
        // as corrupt if the filter drops one without the other.
        cl_engine_set_clcb_sigload(engine, nil, nil)
        return load("bytecode", from: folder, into: engine, signatures: &signatures)
    }

    private func load(_ database: String, from folder: String, into engine: OpaquePointer,
                      signatures: inout UInt32) -> cl_error_t {
        // An update applied as a patch leaves a .cld in place of the .cvd.
        let patched = "\(folder)/\(database).cld"
        let path = FileManager.default.fileExists(atPath: patched) ? patched : "\(folder)/\(database).cvd"
        return cl_load(path, engine, &signatures, UInt32(CL_DB_PHISHING | CL_DB_PHISHING_URLS | CL_DB_BYTECODE))
    }
}
