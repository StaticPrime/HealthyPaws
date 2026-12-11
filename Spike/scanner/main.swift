// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
// Phase 0 prototype of the Scanner: loads ClamAV's signed databases, keeping only the chosen types, and scans files
// through descriptors.
//   scanner <definitions folder> <certs folder> <types, e.g. mac,windows> [files…]
import Foundation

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

func check(_ error: cl_error_t, _ what: String) {
    if error != CL_SUCCESS { fatalError("\(what): \(String(cString: cl_strerror(error)))") }
}

let arguments = CommandLine.arguments
guard arguments.count >= 4 else { fatalError("scanner <definitions> <certs> <types> [files…]") }
let keep = Set(arguments[3].split(separator: ",").map { SignatureType(rawValue: String($0))! })
let loader = DefinitionLoader(keep: keep)

let clock = ContinuousClock()
let loadStart = clock.now
check(cl_init(UInt32(CL_INIT_DEFAULT)), "cl_init")
let engine = cl_engine_new()!
check(cl_engine_set_str(engine, CL_ENGINE_CVDCERTSDIR, arguments[2]), "certs folder")
var signatures: UInt32 = 0
check(loader.load(arguments[1], into: engine, signatures: &signatures), "cl_load")
check(cl_engine_compile(engine), "cl_engine_compile")
let loadTime = clock.now - loadStart
// Unpacking the databases leaves hundreds of MB of freed memory that macOS keeps until it's asked for it back.
let loaded = footprintMB()
_ = malloc_zone_pressure_relief(nil, 0)
print("types \(arguments[3]): \(signatures) signatures loaded, \(loader.skipped) skipped, "
      + "\(loadTime.formatted(.units(allowed: [.seconds, .milliseconds]))), \(loaded) MB, \(footprintMB()) MB after release")

var options = cl_scan_options()
options.parse = ~0
// "@list" stands for every path in the file "list", one per line.
let files = arguments.dropFirst(4).flatMap { argument -> [String] in
    guard argument.hasPrefix("@") else { return [argument] }
    return (try? String(contentsOfFile: String(argument.dropFirst()), encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
}
var total = Duration.zero, found = 0
for path in files {
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
    guard descriptor >= 0 else { print("  \(path): can't open"); continue }
    defer { close(descriptor) }
    var verdict = CL_VERDICT_NOTHING_FOUND
    var name: UnsafePointer<CChar>?
    var scanned: UInt64 = 0
    let start = clock.now
    let error = cl_scandesc_ex(descriptor, path, &verdict, &name, &scanned, engine, &options, nil, nil, nil, nil, nil, nil)
    let took = clock.now - start
    total += took
    let time = took.formatted(.units(allowed: [.seconds, .milliseconds, .microseconds]))
    // ClamAV 1.5 returns CL_VIRUS for a match, although its header says it doesn't.
    let result = verdict != CL_VERDICT_NOTHING_FOUND || error == CL_VIRUS
        ? "FOUND \(name.map { String(cString: $0) } ?? "?")"
        : error == CL_SUCCESS ? "clean" : "error: \(String(cString: cl_strerror(error)))"
    if result != "clean" { found += 1 }
    if result != "clean" || files.count <= 20 { print("  \(path.split(separator: "/").last!): \(result) (\(time))") }
}
if files.count > 20 {
    print("\(files.count) files scanned in \(total.formatted(.units(allowed: [.minutes, .seconds]))), \(found) not clean, \(footprintMB()) MB")
}
if ProcessInfo.processInfo.environment["SCANNER_PAUSE"] != nil { sleep(600) }   // for measuring with vmmap
cl_engine_free(engine)
