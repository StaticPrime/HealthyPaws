// Phase 0 prototype of the Engine: compiles Apple's malware rules with YARA-X's interpreter and scans files.
//   engine <rules files…> -- <files…>
import Foundation

func check(_ result: YRX_RESULT, _ what: String) {
    if result != YRX_SUCCESS { fatalError("\(what): \(yrx_last_error().map { String(cString: $0) } ?? "error \(result.rawValue)")") }
}

func footprintMB() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Int(info.phys_footprint / 1_048_576)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let split = arguments.firstIndex(of: "--") ?? arguments.endIndex
let ruleFiles = arguments[..<split]
// "@list" stands for every path in the file "list", one per line.
let files = arguments[min(split + 1, arguments.endIndex)...].flatMap { argument -> [String] in
    guard argument.hasPrefix("@") else { return [argument] }
    return (try? String(contentsOfFile: String(argument.dropFirst()), encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
}

let clock = ContinuousClock()
let start = clock.now
var compiler: OpaquePointer?
check(yrx_compiler_create(0, &compiler), "compiler")
// A harmless rule for tests, so a match can be checked without any real malware.
check(yrx_compiler_add_source_with_origin(compiler, "rule HealthyPawsTest { strings: $a = \"HEALTHYPAWS-HARMLESS-TEST-MARKER\" condition: $a }", "test"), "test rule")
for path in ruleFiles {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    // Apple's two files define private rules with the same names, so each gets its own namespace.
    check(yrx_compiler_new_namespace(compiler, (path as NSString).lastPathComponent), "namespace")
    check(yrx_compiler_add_source_with_origin(compiler, source, path), (path as NSString).lastPathComponent)
}
let rules = yrx_compiler_build(compiler)!
yrx_compiler_destroy(compiler)
let compileTime = clock.now - start
print("\(yrx_rules_count(rules)) rules compiled in \(compileTime.formatted(.units(allowed: [.seconds, .milliseconds]))), \(footprintMB()) MB")

final class Matches { var names: [String] = [] }
let matches = Matches()
var scanner: OpaquePointer?
check(yrx_scanner_create(rules, &scanner), "scanner")
check(yrx_scanner_on_matching_rule(scanner, { rule, context in
    var identifier: UnsafePointer<UInt8>?
    var length = 0
    guard yrx_rule_identifier(rule, &identifier, &length) == YRX_SUCCESS, let identifier, let context else { return }
    Unmanaged<Matches>.fromOpaque(context).takeUnretainedValue().names.append(
        String(decoding: UnsafeBufferPointer(start: identifier, count: length), as: UTF8.self))
}, Unmanaged.passUnretained(matches).toOpaque()), "callback")

var total = Duration.zero, bytes = 0, shown = 0
for path in files {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped) else { continue }
    matches.names = []
    let begin = clock.now
    let result = data.withUnsafeBytes { yrx_scanner_scan(scanner, $0.bindMemory(to: UInt8.self).baseAddress, data.count) }
    total += clock.now - begin
    bytes += data.count
    check(result, path)
    if !matches.names.isEmpty && shown < 20 { shown += 1; print("  \(path): \(matches.names.joined(separator: ", "))") }
}
print("\(files.count) files, \(bytes / 1_048_576) MB, scanned in \(total.formatted(.units(allowed: [.seconds, .milliseconds]))), \(footprintMB()) MB")
yrx_scanner_destroy(scanner)
yrx_rules_destroy(rules)
