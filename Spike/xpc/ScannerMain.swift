// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

final class Scanner: NSObject, ScannerService {
    private var engine: OpaquePointer?

    func load(types: String, reply: @escaping (String) -> Void) {
        let start = Date()
        let keep = Set(types.split(separator: ",").compactMap { SignatureType(rawValue: String($0)) })
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let certs = Bundle.main.resourcePath else { return reply("no app group or certificates") }
        cl_init(UInt32(CL_INIT_DEFAULT))
        guard let engine = cl_engine_new() else { return reply("no engine") }
        cl_engine_set_str(engine, CL_ENGINE_CVDCERTSDIR, certs)
        cl_engine_set_str(engine, CL_ENGINE_TMPDIR, NSTemporaryDirectory())
        var count: UInt32 = 0
        var error = DefinitionLoader(keep: keep).load(group.appendingPathComponent("Definitions").path,
                                                      into: engine, signatures: &count)
        if error == CL_SUCCESS { error = cl_engine_compile(engine) }
        guard error == CL_SUCCESS else { return reply("load failed: \(String(cString: cl_strerror(error)))") }
        self.engine = engine
        reply("\(count) signatures in \(String(format: "%.1f", -start.timeIntervalSinceNow)) s, \(footprintMB()) MB")
    }

    func scan(_ file: FileHandle, reply: @escaping (String) -> Void) {
        guard let engine else { return reply("not loaded") }
        var options = cl_scan_options()
        options.parse = ~0
        var verdict = CL_VERDICT_NOTHING_FOUND
        var name: UnsafePointer<CChar>?
        var scanned: UInt64 = 0
        let start = Date()
        let error = cl_scandesc_ex(file.fileDescriptor, nil, &verdict, &name, &scanned, engine, &options,
                                   nil, nil, nil, nil, nil, nil)
        let time = String(format: "%.0f ms", -start.timeIntervalSinceNow * 1000)
        if verdict != CL_VERDICT_NOTHING_FOUND || error == CL_VIRUS {
            reply("FOUND \(name.map { String(cString: $0) } ?? "?") (\(time))")
        } else {
            reply(error == CL_SUCCESS ? "clean (\(time))" : "error: \(String(cString: cl_strerror(error)))")
        }
    }

    func probe(path: String, reply: @escaping (String) -> Void) { reply(sandboxProbe(path)) }
}

@main struct Main { static func main() { serve(Scanner(), ScannerService.self) } }
