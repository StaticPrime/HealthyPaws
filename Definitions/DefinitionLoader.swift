// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import PawsWire

/// Loads ClamAV's signed databases as they come, keeping only the chosen types' definitions through ClamAV's load
/// filter, so nothing is rewritten and Cisco's signatures are checked at every load. As it goes, it counts every type's
/// definitions and takes a fingerprint of each, loaded or not.
final class DefinitionLoader {
    private let keep: Set<SignatureType>
    /// Whether the community's stalkerware list is loaded too.
    private let community: Bool
    private var counts = [Int](repeating: 0, count: SignatureType.allCases.count)
    private var sums = [UInt64](repeating: 0, count: SignatureType.allCases.count)
    /// How many of `counts` came from the community's list.
    private var listed = [Int](repeating: 0, count: SignatureType.allCases.count)
    private static let order = Dictionary(uniqueKeysWithValues: SignatureType.allCases.enumerated().map { ($1, $0) })

    init(keep: Set<SignatureType>, community: Bool) {
        self.keep = keep
        self.community = community
    }

    static func certificates() -> String { Bundle.main.resourcePath ?? "" }

    /// A new, compiled engine holding the chosen types from `folder`. The caller frees it.
    func engine(from folder: String) throws -> (engine: OpaquePointer, loaded: Int) {
        guard let engine = cl_engine_new() else { throw LoadError("ClamAV couldn’t make an engine.") }
        var signatures: UInt32 = 0
        var error = cl_engine_set_str(engine, CL_ENGINE_CVDCERTSDIR, Self.certificates())
        if error == CL_SUCCESS { error = cl_engine_set_str(engine, CL_ENGINE_TMPDIR, NSTemporaryDirectory()) }
        // Installers and disk images are often large. What's larger is left unchecked, and the Helper says how many.
        if error == CL_SUCCESS { error = cl_engine_set_num(engine, CL_ENGINE_MAX_FILESIZE, Self.maxFileSize) }
        if error == CL_SUCCESS { error = cl_engine_set_num(engine, CL_ENGINE_MAX_SCANSIZE, Self.maxFileSize * 2) }
        if error == CL_SUCCESS { error = load(folder, into: engine, signatures: &signatures) }
        if error == CL_SUCCESS { error = cl_engine_compile(engine) }
        // Reading the databases frees hundreds of MB that macOS keeps until it's asked for them back.
        _ = malloc_zone_pressure_relief(nil, 0)
        guard error == CL_SUCCESS else {
            cl_engine_free(engine)
            throw LoadError(String(cString: cl_strerror(error)))
        }
        return (engine, Int(signatures))
    }

    static let maxFileSize: Int64 = 500 * 1024 * 1024

    private func load(_ folder: String, into engine: OpaquePointer, signatures: inout UInt32) -> cl_error_t {
        cl_engine_set_clcb_sigload(engine, { kind, name, _, context in
            guard let kind, let name, let context else { return 0 }
            return Unmanaged<DefinitionLoader>.fromOpaque(context).takeUnretainedValue().skip(name, kind: kind) ? 1 : 0
        }, Unmanaged.passUnretained(self).toOpaque())
        // daily first: it carries the ignore list that main's definitions are checked against.
        for database in ["daily", "main"] {
            let error = load(database, from: folder, into: engine, signatures: &signatures)
            if error != CL_SUCCESS { return error }
        }
        // The stalkerware list, sorted into types like the rest. Should it fail to load, scans do without it. It's left
        // out of the counts, since the community's rules are counted by type on their own.
        if community, let list = Self.hashList() {
            let official = counts
            _ = cl_load(list, engine, &signatures, Self.options)
            listed = zip(counts, official).map(-)
        }
        // Bytecode is loaded whole. Each program carries its own trigger, and ClamAV rejects the database as corrupt if
        // the filter drops one without the other.
        cl_engine_set_clcb_sigload(engine, nil, nil)
        return load("bytecode", from: folder, into: engine, signatures: &signatures)
    }

    /// The stalkerware list, once it's been fetched.
    static func hashList() -> String? {
        PawsIdentifiers.rulesFolder().map { CommunityRules.hashDatabase(in: $0).path }
            .flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
    }

    /// What tells one stalkerware list from another, so a new one is loaded.
    static func hashListStamp(community: Bool) -> String {
        guard community, let list = hashList(), let attributes = try? FileManager.default.attributesOfItem(atPath: list) else { return "" }
        return "\(attributes[.size] ?? 0)/\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    /// Of the unwanted programs, those ClamAV only knows as packed are left out: harmless programs are often packed too.
    private static func isPacker(_ name: UnsafePointer<CChar>) -> Bool {
        guard strncmp(name, "PUA.", 4) == 0 else { return false }
        let parts = String(cString: name).split(separator: ".")
        return parts.count > 2 && (parts[2] == "Packer" || parts[2] == "Packed")
    }

    private func skip(_ name: UnsafePointer<CChar>, kind: UnsafePointer<CChar>) -> Bool {
        if Self.isPacker(name) { return true }
        guard let type = SignatureType.type(ofName: name, loadedAs: kind), let index = Self.order[type] else { return false }
        counts[index] += 1
        // FNV-1a of each name, added up: the same names give the same total in any order.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        var next = name
        while next.pointee != 0 {
            hash = (hash ^ UInt64(UInt8(bitPattern: next.pointee))) &* 0x0100_0000_01b3
            next += 1
        }
        sums[index] &+= hash
        return !keep.contains(type)
    }

    private func load(_ database: String, from folder: String, into engine: OpaquePointer,
                      signatures: inout UInt32) -> cl_error_t {
        guard let path = Self.path(of: database, in: folder) else { return CL_EOPEN }
        return cl_load(path, engine, &signatures, Self.options)
    }

    /// Potentially unwanted programs too: what they match is reported, not moved.
    private static let options = UInt32(CL_DB_PHISHING | CL_DB_PHISHING_URLS | CL_DB_BYTECODE | CL_DB_PUA)

    /// An update applied as a patch leaves a .cld in place of the .cvd.
    static func path(of database: String, in folder: String) -> String? {
        ["cld", "cvd"].map { "\(folder)/\(database).\($0)" }.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The versions of the databases in `folder`; nil unless all three are there and readable.
    static func versions(in folder: String) -> DefinitionVersions? {
        var found: [String: (version: Int, built: Date)] = [:]
        for database in ["daily", "main", "bytecode"] {
            guard let path = path(of: database, in: folder), let header = cl_cvdhead(path) else { return nil }
            found[database] = (Int(header.pointee.version), Date(timeIntervalSince1970: TimeInterval(header.pointee.stime)))
            cl_cvdfree(header)
        }
        return DefinitionVersions(daily: found["daily"]!.version, main: found["main"]!.version,
                                  bytecode: found["bytecode"]!.version, built: found["daily"]!.built)
    }

    /// What was counted while loading.
    func summary(versions: DefinitionVersions) -> DefinitionSummary {
        var counted: [String: Int] = [:], fingerprints: [String: String] = [:]
        for (index, type) in SignatureType.allCases.enumerated() {
            counted[type.rawValue] = counts[index] - listed[index]
            fingerprints[type.rawValue] = String(sums[index], radix: 16) + "-" + String(counts[index])
        }
        return DefinitionSummary(versions: versions, counts: counted, fingerprints: fingerprints)
    }
}

struct LoadError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
