import Foundation

/// What the person can ask of something that starts by itself.
public enum StartupChange: String, Codable, Sendable {
    case switchOff, switchOn, remove
}

/// Which startup items HealthyPaws can switch off, switch on or remove, and how that's done to a timed job. A launch
/// agent or daemon is switched off through `launchctl`, and removed to the Dog House, so either can be undone.
public enum StartupControl {
    /// What begins a timed job HealthyPaws switched off. It stays in the crontab, so it can be switched on again.
    public static let cronMarker = "#HealthyPaws off# "

    /// Launch agents, launch daemons and timed jobs, but not Apple's own, or HealthyPaws itself. Background items are
    /// left to System Settings: macOS lets only the app that added one take it away.
    public static func canChange(_ entry: StartupEntry) -> Bool {
        guard [.launchAgent, .launchDaemon, .cronJob].contains(entry.kind),
              [entry.name, entry.path, entry.program ?? ""].allSatisfy({ !$0.contains("com.pugglesoft.HealthyPaws") })
        else { return false }
        // What's only named like Apple's own is what's worth removing.
        return !(entry.name.hasPrefix("com.apple.") && entry.signature?.signer == .apple)
    }

    /// Whether changing it takes an administrator's password: a daemon, or removing what's there for everyone.
    public static func needsAdministrator(_ entry: StartupEntry, _ change: StartupChange) -> Bool {
        switch entry.kind {
        case .launchDaemon: true
        case .launchAgent: change == .remove && entry.path.hasPrefix("/Library/")
        default: false
        }
    }

    /// The app it runs from, when that's still installed: opening the app may add it again.
    public static func app(of entry: StartupEntry) -> String? {
        guard let program = entry.program, let end = program.range(of: ".app/") else { return nil }
        let app = String(program[..<end.lowerBound]) + ".app"
        return FileManager.default.fileExists(atPath: app) ? app : nil
    }

    // MARK: Timed jobs

    /// A crontab line's job, and whether it's on; nil for a comment.
    static func cronLine(_ raw: Substring) -> (job: String, isOn: Bool)? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix(cronMarker) {
            let job = line.dropFirst(cronMarker.count).trimmingCharacters(in: .whitespaces)
            return job.isEmpty || job.hasPrefix("#") ? nil : (job, false)
        }
        return line.hasPrefix("#") ? nil : (line, true)
    }

    /// The crontab with one job switched off, switched on or removed, or nil when that job isn't there as it was
    /// looked at. A job is known by `detail`, the start of its line, as `StartupCheck` gives it.
    public static func crontab(_ text: String, changing detail: String, _ change: StartupChange) -> String? {
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        let matches = lines.indices.filter { index in
            guard case let (job, isOn)? = cronLine(Substring(lines[index])), String(job.prefix(200)) == detail
            else { return false }
            return switch change {
            case .switchOff: isOn
            case .switchOn: !isOn
            case .remove: true
            }
        }
        // Two different jobs that begin alike can't be told apart; the same job twice is changed once.
        guard let index = matches.first,
              Set(matches.compactMap { cronLine(Substring(lines[$0]))?.job }).count == 1,
              case let (job, _)? = cronLine(Substring(lines[index])) else { return nil }
        switch change {
        case .switchOff: lines[index] = cronMarker + job
        case .switchOn: lines[index] = job
        case .remove: lines.remove(at: index)
        }
        // cron ignores a last line that doesn't end.
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }
}
