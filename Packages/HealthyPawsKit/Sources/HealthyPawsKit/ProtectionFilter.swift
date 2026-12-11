import Foundation

/// Why a place is watched.
public enum WatchGroup: String, Codable, Sendable, CaseIterable {
    case downloads, browsers, temporary, startup, hiding, applications, added

    public var title: String {
        switch self {
        case .downloads: "Where downloads arrive"
        case .browsers: "Web browsers"
        case .temporary: "Temporary folders"
        case .startup: "Where things start by themselves"
        case .hiding: "Where malware hides"
        case .applications: "Apps"
        case .added: "Folders you added"
        }
    }
}

public struct WatchedPlace: Codable, Sendable, Equatable, Hashable {
    public var path: String
    public var group: WatchGroup

    public init(path: String, group: WatchGroup) {
        self.path = path
        self.group = group
    }
}

/// What automatic protection watches, and which changes are worth a look. A change is checked when it's in one of the
/// watched places; elsewhere in the home folder, only when the file was downloaded or can be run. HealthyPaws' own app
/// and folders, what's excluded and folders of freshly built programs are left alone.
public struct ProtectionFilter: Sendable {
    public struct Setup: Sendable {
        public var home: String
        /// The person's own temporary and cache folders, under /private/var/folders.
        public var temporary: [String]
        public var browsers: [Browser]
        /// Folders the person added.
        public var added: [String]
        public var excluded: [String]
        /// HealthyPaws' app and its folders: never looked at, so it never flags itself.
        public var own: [String]
        /// Other apps' folders are only looked into with Full Disk Access: without it macOS would ask about each one.
        public var hasFullDiskAccess: Bool

        public init(home: String, temporary: [String] = [], browsers: [Browser] = [], added: [String] = [],
                    excluded: [String] = [], own: [String] = [], hasFullDiskAccess: Bool = true) {
            self.home = home
            self.temporary = temporary
            self.browsers = browsers
            self.added = added
            self.excluded = excluded
            self.own = own
            self.hasFullDiskAccess = hasFullDiskAccess
        }
    }

    /// The watched places, the most particular first.
    public let places: [WatchedPlace]
    /// The folders the file system stream watches: the home folder, and what's outside it.
    public let roots: [String]

    private let home: String
    private let ignored: [String]
    private let browsers: [String]

    public init(_ setup: Setup) {
        let home = TreeWalker.usualPath(setup.home)
        self.home = home
        var places: [WatchedPlace] = []
        func add(_ group: WatchGroup, _ paths: [String]) {
            for path in paths {
                let usual = TreeWalker.usualPath(path)
                if !places.contains(where: { $0.path == usual }) { places.append(WatchedPlace(path: usual, group: group)) }
            }
        }
        func inHome(_ paths: [String]) -> [String] { paths.map { home + "/" + $0 } }

        var downloads = ["Downloads", "Desktop", "Documents"]
        if setup.hasFullDiskAccess {
            downloads += ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads", "Library/Messages/Attachments",
                          "Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media",
                          "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram"]
        }
        add(.downloads, inHome(downloads) + setup.browsers.flatMap(\.downloads))
        add(.browsers, setup.browsers.flatMap(\.folders)
            + ["/Library/Google/Chrome/NativeMessagingHosts", "/Library/Application Support/Mozilla",
               "/Library/Managed Preferences"])
        add(.temporary, ["/private/tmp", "/private/var/tmp"] + setup.temporary)
        add(.startup, inHome(["Library/LaunchAgents", "Library/Application Support", ".zshrc", ".zshenv", ".zprofile",
                              ".zlogin", ".bash_profile", ".bashrc", ".profile"])
            + ["/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/Application Support", "/Users/Shared",
               "/private/etc/pam.d", "/Library/Security/SecurityAgentPlugins"])
        let plugIns = ["Internet Plug-Ins", "PreferencePanes", "Screen Savers", "QuickLook", "Spotlight",
                       "Input Methods", "Services", "Scripts"]
        add(.hiding, inHome(["Library/Caches"] + plugIns.map { "Library/" + $0 })
            + ["/Library/Caches"] + plugIns.map { "/Library/" + $0 })
        add(.applications, ["/Applications", home + "/Applications"])
        add(.added, setup.added)
        self.places = places.sorted { $0.path.utf8.count > $1.path.utf8.count }

        var roots = [home]
        for place in places.map(\.path).sorted(by: { $0.utf8.count < $1.utf8.count })
        where !roots.contains(where: { Self.holds($0, place) }) {
            roots.append(place)
        }
        self.roots = roots

        ignored = (setup.own + setup.excluded + [home + "/Library/Developer", home + "/.Trash"]).map(TreeWalker.usualPath)
            + (setup.hasFullDiskAccess ? [] : [home + "/Library/Containers", home + "/Library/Group Containers"])
        browsers = setup.browsers.flatMap(\.folders).map(TreeWalker.usualPath)
    }

    /// Where a Quick Scan looks: the watched places that are there, and the hidden files and folders at the top of the
    /// home folder.
    public func scanPlaces() -> [WatchedPlace] {
        var found = places
        for name in (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [] where name.hasPrefix(".") {
            let path = home + "/" + name
            if !found.contains(where: { $0.path == path }) { found.append(WatchedPlace(path: path, group: .hiding)) }
        }
        return found.filter { !isIgnored($0.path) && FileManager.default.fileExists(atPath: $0.path) }
    }

    static func holds(_ folder: String, _ path: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    /// Why a path is watched; nil when it's only looked at if it was downloaded or can be run.
    public func group(of path: String) -> WatchGroup? {
        if let place = places.first(where: { Self.holds($0.path, path) }) { return place.group }
        // Hidden files and folders at the top of the home folder are where stealers stage things.
        return path.hasPrefix(home + "/.") ? .hiding : nil
    }

    /// A download still on its way: it's checked once it has its own name.
    public static func isPartialDownload(_ path: String) -> Bool {
        let name = path.utf8
        if [".crdownload", ".opdownload", ".part", ".partial", ".download"].contains(where: { suffix in
            name.count >= suffix.utf8.count && name.suffix(suffix.utf8.count).elementsEqual(suffix.utf8)
        }) { return true }
        return path.contains(".download/")
    }

    /// Whether a path is left alone wherever it came from.
    public func isIgnored(_ path: String) -> Bool {
        if ignored.contains(where: { Self.holds($0, path) }) || Self.isPartialDownload(path) { return true }
        // Our own services' folders, such as where the scanner unpacks archives.
        if path.contains("/com.pugglesoft.HealthyPaws") { return true }
        if TreeWalker.isPrivate(path, in: browsers) { return true }
        // Freshly built programs, by the thousand.
        return path.contains("/DerivedData/") || path.contains("/.build/")
    }

    /// Databases, logs and indexes that apps write all day.
    private static func isBusyFile(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name == ".DS_Store" || name == "LOG" || name == "LOG.old" || name == "LOCK" || name.hasPrefix("MANIFEST-") {
            return true
        }
        return [".db", ".sqlite", ".sqlite3", "-wal", "-shm", "-journal", ".ldb", ".log"].contains { name.hasSuffix($0) }
    }

    /// Whether macOS marked the file as downloaded.
    public static func isDownloaded(_ path: String) -> Bool {
        getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    /// Whether a changed file is one to check.
    public func wants(_ path: String, _ info: stat) -> Bool {
        guard !isIgnored(path) else { return false }
        let runs = info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o111 != 0
        // A name alone doesn't excuse a file that can be run, or that came from somewhere else.
        if Self.isBusyFile(path) { return runs || Self.isDownloaded(path) }
        return group(of: path) != nil || runs || Self.isDownloaded(path)
    }

    /// How long a file has to be left alone before it's read. Droppers run and delete scripts in temporary folders
    /// within seconds, so those barely wait.
    public func delay(for path: String) -> TimeInterval {
        if group(of: path) == .temporary { return 0.2 }
        return ScanRun.app(holding: path) == nil ? 1 : 3
    }
}
