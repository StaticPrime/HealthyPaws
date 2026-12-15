import Foundation

/// Where the health checks look. Tests give a made-up Mac.
public struct HealthPlaces: Sendable {
    public var home: String
    public var library: String
    public var etc: String
    public var pamModules: String
    public var applications: [String]
    public var user: String

    public init(home: String, library: String = "/Library", etc: String = "/private/etc",
                pamModules: String = "/usr/lib/pam", applications: [String], user: String = NSUserName()) {
        self.home = home
        self.library = library
        self.etc = etc
        self.pamModules = pamModules
        self.applications = applications
        self.user = user
    }
}

/// What only macOS's own commands can say, which the Helper asks them.
public struct SystemAnswers: Sendable {
    /// `crontab -l`.
    public var crontab: String
    /// The labels `launchctl` has switched off, and those it has switched on or loaded.
    public var disabled: Set<String>
    public var enabled: Set<String>
    /// `system_profiler SPConfigurationProfileDataType -xml`.
    public var profiles: Data?

    public init(crontab: String = "", disabled: Set<String> = [], enabled: Set<String> = [], profiles: Data? = nil) {
        self.crontab = crontab
        self.disabled = disabled
        self.enabled = enabled
        self.profiles = profiles
    }
}

/// Everything that runs by itself, apart from what browsers add (see `BrowserAddOns`).
public enum StartupCheck {
    public static func entries(_ places: HealthPlaces, answers: SystemAnswers) -> [StartupEntry] {
        launchItems(places, answers) + backgroundItems(places, answers) + loginHooks(places) + cronJobs(answers.crontab)
            + shellProfiles(places) + pamModules(places) + authPlugins(places) + profiles(answers.profiles)
    }

    /// Whether a change at this path can change what starts by itself.
    public static func isStartupPlace(_ path: String) -> Bool {
        ["/LaunchAgents/", "/LaunchDaemons/", "/NativeMessagingHosts/", "/External Extensions/", "/Managed Preferences/",
         "/pam.d/", "/SecurityAgentPlugins/"].contains { path.contains($0) }
            || [".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile", ".profile"]
            .contains((path as NSString).lastPathComponent)
    }

    // MARK: Launch agents and daemons

    private static func launchItems(_ places: HealthPlaces, _ answers: SystemAnswers) -> [StartupEntry] {
        let folders: [(String, StartupEntry.Kind)] = [(places.home + "/Library/LaunchAgents", .launchAgent),
                                                      (places.library + "/LaunchAgents", .launchAgent),
                                                      (places.library + "/LaunchDaemons", .launchDaemon)]
        return folders.flatMap { folder, kind in
            names(folder).filter { $0.hasSuffix(".plist") }.map { file in
                let path = folder + "/" + file
                let name = (file as NSString).deletingPathExtension
                guard let plist = NSDictionary(contentsOfFile: path) else {
                    return StartupEntry(kind: kind, name: name, path: path, detail: "Its settings can’t be read.")
                }
                let label = plist["Label"] as? String ?? name
                var arguments = plist["ProgramArguments"] as? [String] ?? []
                if let program = plist["Program"] as? String {
                    arguments = [program] + arguments.dropFirst()
                }
                var entry = command(arguments, kind: kind, name: label, path: path)
                // Switching one on overrides its own Disabled, as switching it off does the opposite.
                entry.isOn = !answers.disabled.contains(label)
                    && (plist["Disabled"] as? Bool != true || answers.enabled.contains(label))
                posing(&entry, as: label)
                return entry
            }
        }
    }

    /// A command that's started by itself: what it really runs, who signed that, and what stands out.
    static func command(_ arguments: [String], kind: StartupEntry.Kind, name: String, path: String) -> StartupEntry {
        var entry = StartupEntry(kind: kind, name: name, path: path)
        guard let first = arguments.first, !first.isEmpty else { return entry }
        let interpreters = ["sh", "bash", "zsh", "python", "python3", "osascript", "perl", "ruby", "node", "env", "open"]
        var program = first
        if interpreters.contains((first as NSString).lastPathComponent) {
            // It's the script that matters, not Apple's shell that reads it.
            if let script = arguments.dropFirst().first(where: { $0.hasPrefix("/") }) { program = script }
            entry.detail = String(arguments.dropFirst().joined(separator: " ").prefix(200))
            entry.concerns.append(.runsScript)
        }
        if program.hasPrefix("/") {
            entry.program = program
            let signature = CodeSignature.read(program)
            entry.signature = signature
            if signature.signer == .missing {
                entry.concerns.append(.programMissing)
            } else if program == first {
                entry.concerns += concerns(of: signature)
            }
            if isOddPlace(program) { entry.concerns.append(.oddPlace) }
        }
        if fetchesAndRuns(arguments.joined(separator: " ")) { entry.concerns.append(.downloads) }
        return entry
    }

    static func concerns(of signature: CodeSignature) -> [Concern] {
        switch signature.signer {
        case .broken: [.changed]
        case .revoked: [.revoked]
        case .unsigned: [.unsigned]
        case .adHoc: [.noDeveloper]
        case .developerID where !signature.notarised: [.notNotarised]
        case .development: [.notNotarised]
        default: []
        }
    }

    /// Names beginning like Apple's own are for Apple's own.
    private static func posing(_ entry: inout StartupEntry, as label: String) {
        guard label.hasPrefix("com.apple."), entry.signature?.signer != .apple else { return }
        entry.concerns.append(.posesAsApple)
    }

    /// Temporary and shared folders, and hidden files and folders: where malware stages itself. Developers' own tool
    /// folders are hidden too, and left be.
    static func isOddPlace(_ path: String) -> Bool {
        if ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/Users/Shared/"].contains(where: { path.hasPrefix($0) }) {
            return true
        }
        let tools: Set<Substring> = [".local", ".cargo", ".rustup", ".nvm", ".rbenv", ".pyenv", ".volta", ".bun", ".deno",
                                     ".sdkman", ".homebrew"]
        return path.split(separator: "/").contains { $0.hasPrefix(".") && !tools.contains($0) }
    }

    /// What droppers do in one line: get something from elsewhere, or unpack it from text, and run it.
    static func fetchesAndRuns(_ line: String) -> Bool {
        let fetches = line.range(of: #"\b(curl|wget)\b"#, options: .regularExpression) != nil
        let decodes = line.range(of: #"base64\s+(-d|-D|--decode)"#, options: .regularExpression) != nil
        let runs = line.range(of: #"\|\s*(sudo\s+)?(/bin/|/usr/bin/)?(sh|bash|zsh|python3?|osascript|perl)\b"#,
                              options: .regularExpression) != nil
            || line.range(of: #"(eval|sh\s+-c|bash\s+-c|zsh\s+-c)\s+["']?\$\("#, options: .regularExpression) != nil
        return (fetches || decodes) && runs
    }

    // MARK: Background items apps bring with them

    /// The login items and agents inside apps that macOS has switched on. Its full list is in System Settings.
    private static func backgroundItems(_ places: HealthPlaces, _ answers: SystemAnswers) -> [StartupEntry] {
        func on(_ label: String) -> Bool { answers.enabled.contains(label) && !answers.disabled.contains(label) }
        return AppTrust.apps(in: places.applications).flatMap { app -> [StartupEntry] in
            let appName = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
            let contents = app + "/Contents"
            var found: [StartupEntry] = []
            for item in names(contents + "/Library/LoginItems") where item.hasSuffix(".app") {
                let path = contents + "/Library/LoginItems/" + item
                guard let label = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String,
                      on(label) else { continue }
                let signature = CodeSignature.read(path)
                found.append(StartupEntry(kind: .backgroundItem, name: (item as NSString).deletingPathExtension,
                                          path: path, program: path, detail: appName, signature: signature,
                                          concerns: concerns(of: signature)))
            }
            for folder in ["/Library/LaunchAgents", "/Library/LaunchDaemons"] {
                for file in names(contents + folder) where file.hasSuffix(".plist") {
                    let path = contents + folder + "/" + file
                    guard let plist = NSDictionary(contentsOfFile: path), let label = plist["Label"] as? String,
                          on(label) else { continue }
                    let program = (plist["BundleProgram"] as? String).map { app + "/" + $0 }
                        ?? plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
                    var entry = command([program].compactMap { $0 }, kind: .backgroundItem, name: label, path: path)
                    entry.detail = appName
                    found.append(entry)
                }
            }
            // A login item and the agent that starts it are one thing, and the item has the better name.
            let items = found.compactMap { $0.path.hasSuffix(".app") ? $0.path + "/" : nil }
            return found.filter { entry in
                entry.path.hasSuffix(".app") || !items.contains { entry.program?.hasPrefix($0) == true }
            }
        }
    }

    // MARK: The older ways

    private static func loginHooks(_ places: HealthPlaces) -> [StartupEntry] {
        let file = places.library + "/Preferences/com.apple.loginwindow.plist"
        let settings = NSDictionary(contentsOfFile: file)
        return ["LoginHook", "LogoutHook"].compactMap { key in
            guard let program = settings?[key] as? String else { return nil }
            return command([program], kind: .loginHook, name: key, path: file)
        }
    }

    static func cronJobs(_ crontab: String) -> [StartupEntry] {
        crontab.split(separator: "\n").compactMap { raw in
            // One HealthyPaws switched off is still listed, to switch on again.
            guard case let (line, isOn)? = StartupControl.cronLine(raw) else { return nil }
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            // "@reboot command", or five fields of time and then the command. Anything shorter sets a variable.
            let skip = line.hasPrefix("@") ? 1 : 5
            guard words.count > skip, !words[0].contains("=") else { return nil }
            let command = words.dropFirst(skip).map(String.init)
            var entry = self.command(command, kind: .cronJob, name: (command[0] as NSString).lastPathComponent,
                                     path: "crontab")
            entry.detail = String(line.prefix(200))
            entry.isOn = isOn
            if fetchesAndRuns(line), !entry.concerns.contains(.downloads) { entry.concerns.append(.downloads) }
            return entry
        }
    }

    private static func shellProfiles(_ places: HealthPlaces) -> [StartupEntry] {
        let own = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile"]
            .map { (places.home + "/" + $0, true) }
        let system = ["zshenv", "zprofile", "zshrc", "profile", "bashrc"].map { (places.etc + "/" + $0, false) }
        return (own + system).compactMap { path, isOwn in
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            let suspect = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.hasPrefix("#") && fetchesAndRuns($0) }
            // macOS's own are only worth showing when something's been put in them.
            guard isOwn || suspect != nil else { return nil }
            return StartupEntry(kind: .shellProfile, name: (path as NSString).lastPathComponent, path: path,
                                detail: suspect.map { String($0.prefix(200)) }, concerns: suspect == nil ? [] : [.downloads])
        }
    }

    /// Modules that take part in signing in, other than macOS's own.
    private static func pamModules(_ places: HealthPlaces) -> [StartupEntry] {
        let folder = places.etc + "/pam.d"
        var seen = Set<String>()
        return names(folder).flatMap { service -> [StartupEntry] in
            let text = (try? String(contentsOfFile: folder + "/" + service, encoding: .utf8)) ?? ""
            return text.split(separator: "\n").compactMap { line in
                let words = line.split { $0 == " " || $0 == "\t" }
                guard words.count >= 3, !words[0].hasPrefix("#"), words[0] != "include" else { return nil }
                let module = String(words[2])
                let path: String
                if module.hasPrefix("/") {
                    guard !module.hasPrefix(places.pamModules + "/") else { return nil }
                    path = module
                } else {
                    guard module.hasPrefix("pam_"), ![module, module + ".2"].contains(where: {
                        FileManager.default.fileExists(atPath: places.pamModules + "/" + $0)
                    }) else { return nil }
                    path = "/usr/local/lib/pam/" + module
                }
                guard seen.insert(path).inserted else { return nil }
                let signature = CodeSignature.read(path)
                return StartupEntry(kind: .pamModule, name: (module as NSString).lastPathComponent,
                                    path: folder + "/" + service, program: path, detail: service, signature: signature,
                                    concerns: signature.signer == .missing ? [.programMissing] : concerns(of: signature))
            }
        }
    }

    private static func authPlugins(_ places: HealthPlaces) -> [StartupEntry] {
        let folder = places.library + "/Security/SecurityAgentPlugins"
        return names(folder).filter { $0.hasSuffix(".bundle") }.map { name in
            let path = folder + "/" + name
            let signature = CodeSignature.read(path)
            return StartupEntry(kind: .authPlugin, name: (name as NSString).deletingPathExtension, path: path,
                                program: path, signature: signature, concerns: concerns(of: signature))
        }
    }

    /// Configuration profiles can set up a Mac, and a browser, any way they like.
    static func profiles(_ data: Data?) -> [StartupEntry] {
        guard let data, let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else { return [] }
        var found: [StartupEntry] = []
        for section in root.flatMap({ $0["_items"] as? [[String: Any]] ?? [] }) {
            // The profiles that let developers' builds run aren't ones that configure anything.
            guard (section["_name"] as? String)?.contains("provprofiles") != true else { continue }
            for profile in section["_items"] as? [[String: Any]] ?? [] {
                guard let name = profile["_name"] as? String else { continue }
                let organisation = profile["spconfigprofile_organization"] as? String
                found.append(StartupEntry(kind: .profile, name: name, path: "System Settings", detail: organisation))
            }
        }
        return found
    }

    static func names(_ folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }
}
