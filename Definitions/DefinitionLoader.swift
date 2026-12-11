// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import PawsWire

/// Loads ClamAV's signed databases as they come, keeping only the chosen types' definitions through ClamAV's load
/// filter, so nothing is rewritten and Cisco's signatures are checked at every load. As it goes, it counts every type's
/// definitions and takes a fingerprint of each, loaded or not.
final class DefinitionLoader {
    private let keep: Set<SignatureType>
    private var counts = [Int](repeating: 0, count: SignatureType.allCases.count)
    private var sums = [UInt64](repeating: 0, count: SignatureType.allCases.count)
    private static let order = Dictionary(uniqueKeysWithValues: SignatureType.allCases.enumerated().map { ($1, $0) })

    init(keep: Set<SignatureType>) { self.keep = keep }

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
        // Bytecode is loaded whole. Each program carries its own trigger, and ClamAV rejects the database as corrupt if
        // the filter drops one without the other.
        cl_engine_set_clcb_sigload(engine, nil, nil)
        return load("bytecode", from: folder, into: engine, signatures: &signatures)
    }

    private func skip(_ name: UnsafePointer<CChar>, kind: UnsafePointer<CChar>) -> Bool {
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
        return cl_load(path, engine, &signatures, UInt32(CL_DB_PHISHING | CL_DB_PHISHING_URLS | CL_DB_BYTECODE))
    }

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
            counted[type.rawValue] = counts[index]
            fingerprints[type.rawValue] = String(sums[index], radix: 16) + "-" + String(counts[index])
        }
        return DefinitionSummary(versions: versions, counts: counted, fingerprints: fingerprints)
    }
}

struct LoadError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
