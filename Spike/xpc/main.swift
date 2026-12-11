// Plays the Helper: opens the files, passes the descriptors over, and prints what comes back.
//   Host <test folder> <rule files…>
import Foundation

func connect<T>(_ name: String, _ type: Protocol, _ as: T.Type) -> (NSXPCConnection, T) {
    let connection = NSXPCConnection(serviceName: serviceBase + name)
    connection.remoteObjectInterface = NSXPCInterface(with: type)
    connection.resume()
    let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler { print("\(name): \($0.localizedDescription)") } as! T
    return (connection, proxy)
}

func running(_ name: String) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    process.arguments = ["-x", name]
    process.standardOutput = Pipe()
    try? process.run()
    process.waitUntilExit()
    return process.terminationStatus == 0
}

let arguments = CommandLine.arguments
let folder = arguments[1]
let secret = folder + "/marker.txt"     // a file the services were never handed

// The definitions go in the app group's folder, which only HealthyPaws' own apps and services may use.
let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)!
let definitions = group.appendingPathComponent("Definitions")
try FileManager.default.createDirectory(at: definitions, withIntermediateDirectories: true)
let downloaded = URL(fileURLWithPath: folder + "/../definitions")
for file in try FileManager.default.contentsOfDirectory(atPath: downloaded.path) where file.contains(".cvd") {
    let destination = definitions.appendingPathComponent(file)
    if !FileManager.default.fileExists(atPath: destination.path) {
        try FileManager.default.copyItem(at: downloaded.appendingPathComponent(file), to: destination)
    }
}
print("definitions folder: \(definitions.path)")

let (updaterConnection, updater) = connect("Updater", UpdaterService.self, UpdaterService.self)
updater.probe(path: secret) { print("Updater sandbox: \($0)") }
updater.update { print("Updater: \($0)") }

let (scannerConnection, scanner) = connect("Scanner", ScannerService.self, ScannerService.self)
scanner.probe(path: secret) { print("Scanner sandbox: \($0)") }
scanner.load(types: "mac") { print("Scanner: \($0)") }
for name in ["eicar.com", "eicar.zip", "apps/chess.zip", "apps/sys-python3"] {
    guard let file = FileHandle(forReadingAtPath: folder + "/" + name) else { continue }
    scanner.scan(file) { print("Scanner: \(name): \($0)") }
}

let (engineConnection, engine) = connect("Engine", EngineService.self, EngineService.self)
engine.probe(path: secret) { print("Engine sandbox: \($0)") }
var rules = ["test": "rule HealthyPawsTest { strings: $a = \"HEALTHYPAWS-HARMLESS-TEST-MARKER\" condition: $a }"]
for path in arguments.dropFirst(2) { rules[(path as NSString).lastPathComponent] = try String(contentsOfFile: path, encoding: .utf8) }
engine.compile(rules) { print("Engine: \($0)") }
for name in ["marker.txt", "eicar.com", "apps/sys-python3"] {
    guard let file = FileHandle(forReadingAtPath: folder + "/" + name) else { continue }
    engine.scan(file) { print("Engine: \(name): \($0)") }
}

[updaterConnection, scannerConnection, engineConnection].forEach { $0.invalidate() }
print("services running right after: \(["Scanner", "Engine", "Updater"].filter(running))")
sleep(8)
print("services running 8 s later: \(["Scanner", "Engine", "Updater"].filter(running))")
