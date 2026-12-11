import Foundation

final class Engine: NSObject, EngineService {
    private final class Matches { var names: [String] = [] }
    private let matches = Matches()
    private var scanner: OpaquePointer?

    func compile(_ sources: [String: String], reply: @escaping (String) -> Void) {
        let start = Date()
        var compiler: OpaquePointer?
        yrx_compiler_create(0, &compiler)
        for (name, source) in sources.sorted(by: { $0.key < $1.key }) {
            yrx_compiler_new_namespace(compiler, name)
            guard yrx_compiler_add_source_with_origin(compiler, source, name) == YRX_SUCCESS else {
                return reply("\(name): \(yrx_last_error().map { String(cString: $0) } ?? "error")")
            }
        }
        let rules = yrx_compiler_build(compiler)
        yrx_compiler_destroy(compiler)
        yrx_scanner_create(rules, &scanner)
        yrx_scanner_on_matching_rule(scanner, { rule, context in
            var identifier: UnsafePointer<UInt8>?
            var length = 0
            guard yrx_rule_identifier(rule, &identifier, &length) == YRX_SUCCESS, let identifier, let context else { return }
            Unmanaged<Matches>.fromOpaque(context).takeUnretainedValue().names.append(
                String(decoding: UnsafeBufferPointer(start: identifier, count: length), as: UTF8.self))
        }, Unmanaged.passUnretained(matches).toOpaque())
        reply("\(yrx_rules_count(rules)) rules in \(String(format: "%.2f", -start.timeIntervalSinceNow)) s, \(footprintMB()) MB")
    }

    func scan(_ file: FileHandle, reply: @escaping (String) -> Void) {
        var info = stat()
        guard let scanner, fstat(file.fileDescriptor, &info) == 0, info.st_size > 0 else { return reply("nothing to scan") }
        let size = Int(info.st_size)
        guard let bytes = mmap(nil, size, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0), bytes != MAP_FAILED
        else { return reply("can't map") }
        defer { munmap(bytes, size) }
        matches.names = []
        let result = yrx_scanner_scan(scanner, bytes.assumingMemoryBound(to: UInt8.self), size)
        reply(result != YRX_SUCCESS ? "error \(result.rawValue)"
              : matches.names.isEmpty ? "clean" : "FOUND \(matches.names.joined(separator: ", "))")
    }

    func probe(path: String, reply: @escaping (String) -> Void) { reply(sandboxProbe(path)) }
}

@main struct Main { static func main() { serve(Engine(), EngineService.self) } }
