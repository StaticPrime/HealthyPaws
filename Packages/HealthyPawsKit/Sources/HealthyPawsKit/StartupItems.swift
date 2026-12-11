import Darwin
import Foundation

/// What starts by itself on this Mac, and what's running now: where a scan looks first.
public enum StartupItems {
    public static let folders = ["/Library/LaunchAgents", "/Library/LaunchDaemons"]
    private static let profiles = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile"]

    /// The launch agents and daemons, the programs they start, and the shell profiles.
    public static func paths(home: String) -> [String] {
        var found: [String] = []
        for folder in folders + [home + "/Library/LaunchAgents"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
                let path = folder + "/" + name
                found.append(path)
                if let program = program(inPlistAt: path) { found.append(program) }
            }
        }
        found += profiles.map { home + "/" + $0 }
        return unique(found.filter { FileManager.default.fileExists(atPath: $0) })
    }

    /// The program a launch agent or daemon starts.
    public static func program(inPlistAt path: String) -> String? {
        guard let plist = NSDictionary(contentsOfFile: path) else { return nil }
        let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
        guard let program, program.hasPrefix("/") else { return nil }
        return program
    }

    /// The launch agents and daemons that start the program at `path`, or one inside it.
    public static func starting(_ path: String, home: String, folders: [String] = folders) -> [String] {
        var found: [String] = []
        for folder in folders + [home + "/Library/LaunchAgents"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
                let plist = folder + "/" + name
                guard let program = program(inPlistAt: plist), program == path || program.hasPrefix(path + "/") else { continue }
                found.append(plist)
            }
        }
        return found.sorted()
    }

    /// The programs running now, except macOS's own.
    public static func runningPrograms() -> [String] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard bytes > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let paths = pids.prefix(Int(bytes)).compactMap { pid -> String? in
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            guard length > 0 else { return nil }
            return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        }
        return unique(paths.map(TreeWalker.usualPath).filter { path in
            !["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/"].contains { path.hasPrefix($0) }
        })
    }

    private static func unique(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }
}
