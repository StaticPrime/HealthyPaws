// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import os
import PawsWire

/// HealthyPaws' scanner on ClamAV's code. It's sandboxed with no network, reads the definitions and the files it's
/// handed already open, unpacks archives in its own temporary folder, and leaves when the Helper has no more for it.
final class Scanner: NSObject, ScannerService, @unchecked Sendable {
    /// An engine that stays until the last scan using it is done.
    private final class Engine: @unchecked Sendable {
        let pointer: OpaquePointer
        let types: Set<SignatureType>
        let versions: DefinitionVersions
        let summary: DefinitionSummary
        let loaded: Int
        /// What stalkerware list it holds, if any.
        let list: String

        init(pointer: OpaquePointer, types: Set<SignatureType>, versions: DefinitionVersions, summary: DefinitionSummary,
             loaded: Int, list: String) {
            self.list = list
            self.pointer = pointer
            self.types = types
            self.versions = versions
            self.summary = summary
            self.loaded = loaded
        }

        deinit { cl_engine_free(pointer) }
    }

    private let current = OSAllocatedUnfairLock<Engine?>(initialState: nil)
    private let loading = DispatchQueue(label: "load", qos: .utility)
    private let scanning = DispatchQueue(label: "scan", qos: .utility, attributes: .concurrent)
    private let log = Logger(subsystem: PawsIdentifiers.scanner, category: "Scanner")

    override init() {
        super.init()
        _ = cl_init(UInt32(CL_INIT_DEFAULT))
        // ClamAV prints what it thinks of each file; only its errors are worth keeping.
        cl_set_clcb_msg { severity, _, message, _ in
            guard severity == CL_MSG_ERROR, let message else { return }
            Logger(subsystem: PawsIdentifiers.scanner, category: "ClamAV")
                .error("\(String(cString: message), privacy: .private)")
        }
    }

    func load(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
        loading.async { [self] in reply(Wire.encode(load(Wire.decode(LoadRequest.self, from: request)))) }
    }

    private func load(_ request: LoadRequest?) -> LoadReply {
        guard let request, let folder = PawsIdentifiers.definitionsFolder()?.path else {
            return LoadReply(error: "The scanner couldn’t find the definitions’ folder.")
        }
        guard let versions = DefinitionLoader.versions(in: folder) else {
            return LoadReply(error: "The virus definitions haven’t downloaded yet.")
        }
        let types = Set(request.types)
        if let engine = current.withLock({ $0 }), engine.types == types, engine.versions == versions,
           engine.list == DefinitionLoader.hashListStamp(community: request.community) {
            return LoadReply(summary: engine.summary, loaded: engine.loaded)
        }
        // The old engine goes first: with every type loaded, two at once would take twice the memory.
        current.withLock { $0 = nil }
        do {
            let loader = DefinitionLoader(keep: types, community: request.community)
            let list = DefinitionLoader.hashListStamp(community: request.community)
            let (pointer, loaded) = try loader.engine(from: folder)
            let engine = Engine(pointer: pointer, types: types, versions: versions,
                                summary: loader.summary(versions: versions), loaded: loaded, list: list)
            current.withLock { $0 = engine }
            return LoadReply(summary: engine.summary, loaded: loaded)
        } catch {
            log.error("Loading failed: \(error.localizedDescription, privacy: .public)")
            return LoadReply(error: error.localizedDescription)
        }
    }

    func scan(_ file: FileHandle, name: String, reply: @escaping @Sendable (Data) -> Void) {
        let handle = SendableHandle(file)
        scanning.async { [self] in reply(Wire.encode(scan(handle.file, name: name))) }
    }

    private struct SendableHandle: @unchecked Sendable {
        let file: FileHandle
        init(_ file: FileHandle) { self.file = file }
    }

    private func scan(_ file: FileHandle, name: String) -> ScanReply {
        // While other definitions are being loaded there's no engine: the file waits for it.
        loading.sync {}
        guard let engine = current.withLock({ $0 }) else {
            return ScanReply(.failed, error: "The definitions aren’t loaded.")
        }
        var options = cl_scan_options()
        options.parse = ~0
        options.general = UInt32(CL_SCAN_GENERAL_HEURISTICS)
        var verdict = CL_VERDICT_NOTHING_FOUND
        var alert: UnsafePointer<CChar>?
        var scanned: UInt64 = 0
        let error = cl_scandesc_ex(file.fileDescriptor, name, &verdict, &alert, &scanned, engine.pointer, &options,
                                   nil, nil, nil, nil, nil, nil)
        // ClamAV marks the names from lists nobody signed, as the stalkerware list is.
        let found = alert.map { String(cString: $0).replacingOccurrences(of: ".UNOFFICIAL", with: "") }
        // ClamAV 1.5 returns CL_VIRUS for a strong match, besides setting the verdict.
        if verdict == CL_VERDICT_STRONG_INDICATOR { return ScanReply(.threat, name: found ?? "Unnamed") }
        if verdict == CL_VERDICT_POTENTIALLY_UNWANTED { return ScanReply(.suspicious, name: found ?? "Unnamed") }
        if error == CL_VIRUS { return ScanReply(.threat, name: found ?? "Unnamed") }
        if error == CL_SUCCESS { return ScanReply(.clean) }
        return ScanReply(.failed, error: String(cString: cl_strerror(error)))
    }
}

@main
enum Main {
    static func main() {
        let delegate = ServiceListener(Scanner(), ScannerService.self)
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        withExtendedLifetime(delegate) { listener.resume() }
    }
}
