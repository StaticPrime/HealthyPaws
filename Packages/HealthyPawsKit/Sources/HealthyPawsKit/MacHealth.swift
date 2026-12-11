import Foundation

// What the Mac health checks find: what starts by itself, whether apps are what their developers signed, and who can
// watch or control the Mac. Nothing here is moved or changed: it's reported, in plain words.

/// Something about an item that's worth saying.
public enum Concern: String, Codable, Sendable, CaseIterable {
    case revoked, changed, unsigned, noDeveloper, notNotarised, openedAnyway, oddPlace, downloads, posesAsApple, programMissing
    case fromOutside, runsScript, notInstalled, unverifiedWatcher, startsAndWatches

    public enum Level: Int, Codable, Sendable, Comparable {
        /// Worth knowing.
        case notice = 1
        /// Worth looking at.
        case warning = 2

        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public var level: Level {
        switch self {
        case .revoked, .changed, .openedAnyway, .oddPlace, .downloads, .posesAsApple, .unverifiedWatcher, .startsAndWatches: .warning
        case .unsigned, .noDeveloper, .notNotarised, .programMissing, .fromOutside, .runsScript, .notInstalled: .notice
        }
    }

    public var text: String {
        switch self {
        case .revoked: "Its developer’s certificate has been withdrawn. Get a fresh copy from them, or don’t use it."
        case .changed: "It isn’t as its developer signed it: something has been changed or left out."
        case .unsigned: "It isn’t signed, so there’s no telling who made it."
        case .noDeveloper: "It’s signed without a developer’s name."
        case .notNotarised: "No sign was found that Apple has checked it."
        case .openedAnyway: "It was opened although macOS couldn’t check it."
        case .oddPlace: "It runs from a hidden, shared or temporary place."
        case .downloads: "It fetches or unpacks something and runs it."
        case .posesAsApple: "It’s named as if it were part of macOS, but isn’t Apple’s."
        case .programMissing: "What it starts is no longer there."
        case .fromOutside: "It was added from outside the browser."
        case .runsScript: "It runs a script."
        case .notInstalled: "The app it was given to is no longer there."
        case .unverifiedWatcher: "Its developer hasn’t been checked, and it can see or control your Mac."
        case .startsAndWatches: "It starts by itself, and can see or control your Mac."
        }
    }
}

extension Collection where Element == Concern {
    public var level: Concern.Level? { map(\.level).max() }
}

/// Something that runs, or can run, without being asked.
public struct StartupEntry: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case launchDaemon, launchAgent, backgroundItem, loginHook, cronJob, shellProfile, pamModule, authPlugin, profile
        case browserExtension, nativeHelper, browserPolicy

        public var title: String {
            switch self {
            case .launchDaemon: "Starts with the Mac"
            case .launchAgent: "Starts when you log in"
            case .backgroundItem: "Background item"
            case .loginHook: "Login hook"
            case .cronJob: "Timed job"
            case .shellProfile: "Runs when Terminal opens"
            case .pamModule: "Sign-in module"
            case .authPlugin: "Login window plug-in"
            case .profile: "Configuration profile"
            case .browserExtension: "Browser add-on"
            case .nativeHelper: "Browser helper program"
            case .browserPolicy: "Browser rule"
            }
        }
    }

    public var kind: Kind
    public var name: String
    /// The file that makes it run.
    public var path: String
    /// What it runs.
    public var program: String?
    /// The app or browser it belongs to, or the line that stands out.
    public var detail: String?
    public var signature: CodeSignature?
    public var isOn: Bool
    public var concerns: [Concern]

    public init(kind: Kind, name: String, path: String, program: String? = nil, detail: String? = nil,
                signature: CodeSignature? = nil, isOn: Bool = true, concerns: [Concern] = []) {
        self.kind = kind
        self.name = name
        self.path = path
        self.program = program
        self.detail = detail
        self.signature = signature
        self.isOn = isOn
        self.concerns = concerns
    }

    public var id: String { [kind.rawValue, path, name, program ?? ""].joined(separator: "|") }
    /// What makes it the same item after an update, whose program may have moved.
    public var identity: String { [kind.rawValue, path, name].joined(separator: "|") }
}

/// An app, and whether it's what its developer signed.
public struct AppRecord: Codable, Sendable, Identifiable, Equatable {
    public var name: String
    public var path: String
    public var version: String
    public var signature: CodeSignature
    public var concerns: [Concern]

    public var id: String { path }

    public init(name: String, path: String, version: String = "", signature: CodeSignature, concerns: [Concern] = []) {
        self.name = name
        self.path = path
        self.version = version
        self.signature = signature
        self.concerns = concerns
    }
}

/// One thing macOS lets one app do that spyware would want to.
public struct PrivacyGrant: Codable, Sendable, Identifiable, Equatable {
    public enum Access: String, Codable, Sendable, CaseIterable {
        case screen, keystrokes, control, allFiles, camera, microphone

        public var title: String {
            switch self {
            case .screen: "See your screen"
            case .keystrokes: "Read what you type"
            case .control: "Control your Mac"
            case .allFiles: "Read all your files"
            case .camera: "Use the camera"
            case .microphone: "Use the microphone"
            }
        }

        /// The names macOS records it under.
        var services: [String] {
            switch self {
            case .screen: ["kTCCServiceScreenCapture"]
            case .keystrokes: ["kTCCServiceListenEvent"]
            case .control: ["kTCCServiceAccessibility", "kTCCServicePostEvent"]
            case .allFiles: ["kTCCServiceSystemPolicyAllFiles"]
            case .camera: ["kTCCServiceCamera"]
            case .microphone: ["kTCCServiceMicrophone"]
            }
        }

        /// Where macOS lets it be taken away.
        public var settingsURL: URL {
            let pane = switch self {
            case .screen: "ScreenCapture"
            case .keystrokes: "ListenEvent"
            case .control: "Accessibility"
            case .allFiles: "AllFiles"
            case .camera: "Camera"
            case .microphone: "Microphone"
            }
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!
        }

        /// Whether it lets an app watch or take over the Mac, rather than see or hear a room.
        var isWatching: Bool { self != .camera && self != .microphone }
    }

    public var access: Access
    /// The bundle identifier or path macOS records.
    public var client: String
    public var name: String
    public var path: String?
    public var signature: CodeSignature?
    public var concerns: [Concern]

    public var id: String { access.rawValue + "|" + client }

    public init(access: Access, client: String, name: String, path: String? = nil, signature: CodeSignature? = nil,
                concerns: [Concern] = []) {
        self.access = access
        self.client = client
        self.name = name
        self.path = path
        self.signature = signature
        self.concerns = concerns
    }
}

public struct HealthReport: Codable, Sendable, Equatable {
    public var checkedAt: Date
    public var startup: [StartupEntry]
    public var apps: [AppRecord]
    public var privacy: [PrivacyGrant]
    /// What couldn't be looked at, in plain words.
    public var unread: [String]
    /// The permissions macOS doesn't let any app see the holders of.
    public var unlisted: [PrivacyGrant.Access]
    /// Whether it was made with Full Disk Access.
    public var fullAccess: Bool
    /// When the apps were last gone through, which not every look does.
    public var appsCheckedAt: Date?

    public init(checkedAt: Date, startup: [StartupEntry] = [], apps: [AppRecord] = [], privacy: [PrivacyGrant] = [],
                unread: [String] = [], unlisted: [PrivacyGrant.Access] = [], fullAccess: Bool = true) {
        self.checkedAt = checkedAt
        self.startup = startup
        self.apps = apps
        self.privacy = privacy
        self.unread = unread
        self.unlisted = unlisted
        self.fullAccess = fullAccess
    }

    /// How many things are worth looking at, and how many only worth knowing.
    public func count(_ level: Concern.Level) -> Int {
        (startup.map(\.concerns) + apps.map(\.concerns) + privacy.map(\.concerns)).count { $0.level == level }
    }

    /// Puts two findings together: something that starts by itself and can watch the Mac, and isn't from a developer
    /// anyone has checked, is how spyware behaves.
    public mutating func crossReference() {
        // What's left over from something that's gone can't watch anything.
        let watchers = privacy.filter {
            $0.access.isWatching && $0.signature?.isVerified != true && !$0.concerns.contains(.notInstalled)
        }.compactMap(\.path)
        for index in startup.indices {
            startup[index].concerns.removeAll { $0 == .startsAndWatches }
            guard let program = startup[index].program, startup[index].signature?.isVerified != true,
                  startup[index].signature?.signer != .unreadable,
                  watchers.contains(where: { program == $0 || program.hasPrefix($0 + "/") }) else { continue }
            startup[index].concerns.append(.startsAndWatches)
        }
    }

    /// HealthyPaws doesn't warn about the app at `app`, which is itself, unless that has been changed.
    public mutating func spare(_ app: String) {
        func within(_ path: String?) -> Bool { path.map { $0 == app || $0.hasPrefix(app + "/") } ?? false }
        for index in startup.indices where within(startup[index].program) || within(startup[index].path) {
            startup[index].concerns.removeAll { $0 != .changed }
        }
        for index in apps.indices where within(apps[index].path) { apps[index].concerns.removeAll { $0 != .changed } }
        for index in privacy.indices where within(privacy[index].path) {
            privacy[index].concerns.removeAll { $0 != .changed }
        }
    }

    /// What has appeared since `old` that someone should hear about: new ways for something to run by itself.
    public func appeared(since old: HealthReport) -> [StartupEntry] {
        let known = Set(old.startup.map(\.identity))
        return startup.filter { entry in
            guard !known.contains(entry.identity), entry.signature?.signer != .apple,
                  !entry.path.contains("com.pugglesoft.HealthyPaws") else { return false }
            return switch entry.kind {
            // Adding one from inside the browser is the person's own doing.
            case .browserExtension: entry.concerns.contains(.fromOutside)
            case .shellProfile: entry.concerns.contains(.downloads)
            case .backgroundItem: false
            default: true
            }
        }
    }
}

/// How the checks stand, for Home.
public struct HealthSummary: Codable, Sendable, Equatable {
    public var checkedAt: Date?
    public var warnings: Int
    public var notices: Int
    public var isChecking: Bool
    public var appsCheckedAt: Date?

    public init(checkedAt: Date? = nil, warnings: Int = 0, notices: Int = 0, isChecking: Bool = false,
                appsCheckedAt: Date? = nil) {
        self.checkedAt = checkedAt
        self.warnings = warnings
        self.notices = notices
        self.isChecking = isChecking
        self.appsCheckedAt = appsCheckedAt
    }
}

/// What to do when what was found is of a kind that takes passwords: removing it doesn't take those back.
public enum StealerAdvice {
    private static let families = ["amos", "atomicstealer", "odyssey", "poseidon", "banshee", "soma", "cthulhu",
                                   "realst", "psw"]

    public static func applies(to name: String) -> Bool {
        name.lowercased().split { !$0.isLetter }.contains { word in
            word.contains("stealer") || families.contains(String(word))
        }
    }

    public static let title = "This kind of malware steals passwords"
    public static let steps = [
        "From another device, change the passwords for your Apple Account, email and banks, then the rest.",
        "In each of those accounts, sign out everywhere else, so stolen sign-ins stop working.",
        "If you keep cryptocurrency on this Mac, move it to a new wallet made on another device.",
        "Move what was found to the Dog House, restart your Mac, then run a System Scan.",
    ]
}
