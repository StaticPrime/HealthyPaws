// Phase 0: how many file events one FSEvents stream over the watched places brings, and what handling them costs.
//   watch <seconds> [list the busiest folders]
// It keeps counts only. It reads the first bytes of changed files in temporary and developer folders alone, so a run
// from a terminal never raises a privacy prompt; elsewhere it only asks the file system about them.
import CoreServices
import Foundation

let home = NSHomeDirectory()
let arguments = CommandLine.arguments
let seconds = arguments.count > 1 ? Double(arguments[1]) ?? 60 : 60
let listBusiest = arguments.count > 2

func darwinFolder(_ name: Int32) -> String {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    _ = confstr(name, &buffer, buffer.count)
    return "/private" + String(cString: buffer)
}
let temporary = darwinFolder(_CS_DARWIN_USER_TEMP_DIR)
let perUser = URL(fileURLWithPath: temporary).deletingLastPathComponent().path

let roots = [home, "/Applications", "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/Application Support",
             "/Users/Shared", "/private/tmp", "/private/var/tmp", perUser, "/Volumes"]

let browsers = ["/Google/Chrome", "/BraveSoftware", "/Firefox", "/Microsoft Edge", "/com.apple.Safari", "/Arc",
                "/Chromium", "/Vivaldi", "/com.operasoftware"]

func place(_ path: String) -> String {
    if path.contains("/DerivedData/") || path.contains("/.build/") { return "build folders (skipped)" }
    if path.hasPrefix("/private/tmp") || path.hasPrefix("/private/var") { return "temporary" }
    if path.hasPrefix("/Applications") { return "applications" }
    if ["/Downloads/", "/Desktop/", "/Documents/"].contains(where: { path.hasPrefix(home + $0) }) { return "downloads" }
    if path.hasPrefix(home + "/Library/") || path.hasPrefix("/Library/") {
        if browsers.contains(where: { path.contains($0) }) { return "browsers" }
        if path.contains("/Application Support/") { return "application support" }
        if path.contains("/Caches/") { return "caches" }
        return "other library"
    }
    return "rest of home"
}

/// App databases and logs, skipped by name before anything is read.
func skippedByName(_ path: String) -> Bool {
    [".db", ".db-wal", ".db-shm", ".sqlite", ".sqlite-wal", ".sqlite-shm", "-journal", ".log", ".ldb"]
        .contains { path.hasSuffix($0) }
}

/// Whether the file is a kind Standard checks: a program, script, installer, archive or disk image.
func worthScanning(_ path: String) -> Bool {
    if [".dmg", ".pkg", ".iso", ".command", ".scpt", ".plist"].contains(where: { path.hasSuffix($0) }) { return true }
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    var head = [UInt8](repeating: 0, count: 4)
    guard read(descriptor, &head, 4) == 4 else { return false }
    let magics: [[UInt8]] = [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe], Array("PK\u{3}\u{4}".utf8),
                             Array("xar!".utf8), [0x1f, 0x8b]]
    return magics.contains { head.starts(with: $0) } || head.starts(with: Array("#!".utf8))
}

struct Tally { var events = 0, files = 0, scan = 0 }
var tallies: [String: Tally] = [:]
var busiest: [String: Int] = [:]
var waiting: Set<String> = []
var total = 0, lost = 0, peak = 0, sawTemporary = false
let probeName = "healthypaws-watch-probe"

let callback: FSEventStreamCallback = { _, _, count, pathPointers, flags, _ in
    let paths = Unmanaged<CFArray>.fromOpaque(pathPointers).takeUnretainedValue() as! [String]
    total += count
    peak = max(peak, count)
    for index in 0..<count {
        let path = paths[index], flag = Int(flags[index])
        if flag & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagKernelDropped
                   | kFSEventStreamEventFlagUserDropped) != 0 { lost += 1 }
        if path.hasSuffix(probeName) { sawTemporary = true }
        let kind = place(path)
        tallies[kind, default: Tally()].events += 1
        if listBusiest {
            let parts = path.replacingOccurrences(of: home, with: "~").split(separator: "/").dropLast()
            busiest[parts.prefix(4).joined(separator: "/"), default: 0] += 1
        }
        let changed = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemModified
            | kFSEventStreamEventFlagItemRenamed
        if flag & kFSEventStreamEventFlagItemIsFile != 0, flag & changed != 0, kind != "build folders (skipped)",
           !skippedByName(path) {
            waiting.insert(path)
        }
    }
}

/// Every 2 s, as if each changed file had settled: one look per file.
func lookAtWaiting() {
    for path in waiting {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { continue }
        let kind = place(path)
        tallies[kind, default: Tally()].files += 1
        let readable = kind == "temporary" || path.hasPrefix(home + "/GitHub/") || path.hasPrefix(home + "/Library/Developer/")
        if readable, worthScanning(path) || info.st_mode & S_IXUSR != 0 { tallies[kind, default: Tally()].scan += 1 }
    }
    waiting.removeAll(keepingCapacity: true)
}

let queue = DispatchQueue(label: "watch")
let stream = FSEventStreamCreate(nil, callback, nil, roots as CFArray,
                                 FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
                                 FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents
                                                          | kFSEventStreamCreateFlagUseCFTypes))!
FSEventStreamSetDispatchQueue(stream, queue)
guard FSEventStreamStart(stream) else { fatalError("can't start the stream") }

func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
        + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
}

let cpuBefore = cpuSeconds()
let timer = DispatchSource.makeTimerSource(queue: queue)
timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(500))
timer.setEventHandler { lookAtWaiting() }
timer.resume()
queue.asyncAfter(deadline: .now() + 3) {
    let probe = URL(fileURLWithPath: temporary).appendingPathComponent(probeName)
    FileManager.default.createFile(atPath: probe.path, contents: Data("probe".utf8))
    try? FileManager.default.removeItem(at: probe)
}
Thread.sleep(forTimeInterval: seconds)

queue.sync {
    lookAtWaiting()
    let cpu = cpuSeconds() - cpuBefore
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    print(String(format: "%.0f s: %d events (%.0f/s, busiest second %d), %d lost, CPU %.1f s = %.2f%% of one core, %d MB",
                 seconds, total, Double(total) / seconds, peak, lost, cpu, 100 * cpu / seconds,
                 Int(info.phys_footprint / 1_048_576)))
    print("per-user temporary folder reported: \(sawTemporary ? "yes" : "no")")
    for (kind, tally) in tallies.sorted(by: { $0.value.events > $1.value.events }) {
        print("  \(kind): \(tally.events) events, \(tally.files) files looked at, \(tally.scan) of a kind to scan")
    }
    for (folder, count) in busiest.sorted(by: { $0.value > $1.value }).prefix(12) { print("    \(count)  \(folder)") }
}
