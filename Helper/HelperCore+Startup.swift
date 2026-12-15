import Foundation
import HealthyPawsKit

/// Switching off, switching on and removing what starts by itself, once the person has asked. A launch agent or
/// daemon is removed to the Dog House, so it can be put back; a timed job switched off stays in the crontab.
extension HelperCore {
    /// Only what the last look listed, and then a fresh look, so the answer is what the Mac holds now.
    func changeStartup(_ id: String, _ change: StartupChange) async -> String? {
        guard let entry = healthReport?.startup.first(where: { $0.id == id }), StartupControl.canChange(entry) else {
            return "That isn’t listed any more. Press Check Now and try again."
        }
        let dogHouse = dogHouse
        // An administrator's password may be asked for, so this stays off the main thread.
        let problem = await Task.detached(priority: .userInitiated) {
            StartupChanges.apply(change, to: entry, dogHouse: dogHouse)
        }.value
        log.notice("Startup item \(change.rawValue, privacy: .public): \(problem ?? "done", privacy: .public)")
        if change == .remove { reload() }
        await checkHealthNow()
        return problem
    }
}

private nonisolated enum StartupChanges {
    static func apply(_ change: StartupChange, to entry: StartupEntry, dogHouse: DogHouse) -> String? {
        do {
            switch entry.kind {
            case .cronJob: try cron(change, entry)
            case .launchDaemon: try daemon(change, entry, dogHouse)
            default: try agent(change, entry, dogHouse)
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    // MARK: Launch agents and daemons

    /// An agent runs as the person, so switching it is theirs to do. One in /Library/LaunchAgents is switched for
    /// them alone; removing it, for everyone, takes an administrator.
    private static func agent(_ change: StartupChange, _ entry: StartupEntry, _ dogHouse: DogHouse) throws {
        let service = "gui/\(getuid())/\(entry.name)"
        switch change {
        case .switchOff:
            guard launchctl(["disable", service]) else { throw Failure("macOS didn’t switch it off.") }
            _ = launchctl(["bootout", service])
        case .switchOn:
            guard launchctl(["enable", service]) else { throw Failure("macOS didn’t switch it on.") }
            // Not loaded until now, or already running: either way, it starts at the next login.
            _ = launchctl(["bootstrap", "gui/\(getuid())", entry.path])
        case .remove:
            _ = launchctl(["bootout", service])
            try dogHouse.take(entry.path, name: entry.name, source: .startupItem)
        }
    }

    /// A daemon runs for the whole Mac, so all of this asks for an administrator's password, once.
    private static func daemon(_ change: StartupChange, _ entry: StartupEntry, _ dogHouse: DogHouse) throws {
        switch change {
        case .switchOff, .switchOn:
            try AdminFiles().switchDaemon(entry.name, plist: entry.path, on: change == .switchOn)
        case .remove:
            try dogHouse.take(entry.path, name: entry.name, source: .startupItem, stopping: "system/\(entry.name)")
        }
    }

    private static func launchctl(_ arguments: [String]) -> Bool {
        run("/bin/launchctl", arguments).status == 0
    }

    // MARK: Timed jobs

    private static func cron(_ change: StartupChange, _ entry: StartupEntry) throws {
        let current = run("/usr/bin/crontab", ["-l"])
        guard current.status == 0, let detail = entry.detail,
              let changed = StartupControl.crontab(String(decoding: current.output, as: UTF8.self), changing: detail,
                                                   change) else {
            throw Failure("Your timed jobs have changed since they were looked at. Press Check Now and try again.")
        }
        // Read back, as crontab can fail without saying so when macOS doesn't let it change the list.
        let written = changed.isEmpty ? run("/usr/bin/crontab", ["-r"]) : run("/usr/bin/crontab", ["-"], input: Data(changed.utf8))
        guard written.status == 0,
              String(decoding: run("/usr/bin/crontab", ["-l"]).output, as: UTF8.self) == changed else {
            throw Failure("macOS didn’t let HealthyPaws change your timed jobs. Check that HealthyPaws Helper has Full Disk Access.")
        }
    }

    // MARK: Running macOS's commands

    private static func run(_ program: String, _ arguments: [String], input: Data? = nil) -> (status: Int32, output: Data) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let feed = input.map { _ in Pipe() }
        process.standardInput = feed ?? FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, Data()) }
        if let feed, let input {
            feed.fileHandleForWriting.write(input)
            try? feed.fileHandleForWriting.close()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}
