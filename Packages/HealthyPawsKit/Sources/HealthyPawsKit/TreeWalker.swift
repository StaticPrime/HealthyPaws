import Foundation

/// Goes through folders, one file at a time, without following links, downloading anything from iCloud, or reading
/// what macOS itself protects.
public struct TreeWalker {
    /// Where macOS's writable volume is mounted. Everything on it is also reached by its usual path (`/Users/…`), which
    /// is the one HealthyPaws shows and remembers.
    public static let dataVolume = "/System/Volumes/Data"

    private static let datalessFlag: UInt32 = 0x4000_0000      // SF_DATALESS: in iCloud, not on this Mac
    private static let restrictedFlag: UInt32 = 0x0008_0000    // SF_RESTRICTED: protected by System Integrity Protection

    // Everything below runs once for each of millions of files, so paths are compared byte for byte.
    private static let dataPrefix = dataVolume + "/"
    private static let dataVolumeLength = dataVolume.utf8.count

    /// Files and folders never looked at, by their usual paths, and what's inside each begins with.
    private let excluded: [String]
    private let insideExcluded: [String]
    /// Browsers' folders besides the well-known ones, whose private files are never read either.
    private let browsers: [String]
    /// Whether to stay on the volume each starting folder is on.
    public var staysOnVolume: Bool

    public init(excluded: [String] = [], browsers: [String] = [], staysOnVolume: Bool = true) {
        let usual = excluded.map(Self.usualPath)
        self.excluded = usual
        insideExcluded = usual.map { $0 == "/" ? "/" : $0 + "/" }
        self.browsers = browsers
        self.staysOnVolume = staysOnVolume
    }

    public static func usualPath(_ path: String) -> String {
        var path = path
        if begins(path, with: dataPrefix) {
            path = path.withCString { String(cString: $0 + dataVolumeLength) }
        }
        while path.utf8.count > 1, path.utf8.last == UInt8(ascii: "/") { path.removeLast() }
        return path
    }

    private static func begins(_ path: String, with prefix: String) -> Bool {
        strncmp(path, prefix, prefix.utf8.count) == 0
    }

    public func isExcluded(_ path: String) -> Bool {
        excluded.contains(path) || insideExcluded.contains { Self.begins(path, with: $0) }
    }

    /// Calls `visit` with each file under `root` (or `root` itself, when it's a file), until it returns false. Returns
    /// false when it did.
    @discardableResult
    public func walk(_ root: String, _ visit: (_ path: String, _ info: stat) -> Bool) -> Bool {
        let flags = FTS_PHYSICAL | FTS_NOCHDIR | (staysOnVolume ? FTS_XDEV : 0)
        // A slash on the end would be doubled in every path under it.
        guard let argument = strdup(Self.trimmed(root)) else { return true }
        defer { free(argument) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [argument, nil]
        guard let tree = arguments.withUnsafeMutableBufferPointer({ fts_open($0.baseAddress!, flags, nil) }) else {
            return true
        }
        defer { fts_close(tree) }
        while let node = fts_read(tree) {
            let kind = Int32(node.pointee.fts_info)
            guard kind == FTS_F || kind == FTS_D, let found = node.pointee.fts_statp else { continue }
            let info = found.pointee
            let raw = UnsafePointer<CChar>(node.pointee.fts_path!)
            let onDataVolume = strncmp(raw, Self.dataPrefix, Self.dataVolumeLength + 1) == 0
            let path = String(cString: onDataVolume ? raw + Self.dataVolumeLength : raw)
            if kind == FTS_D {
                if info.st_flags & Self.datalessFlag != 0 || isExcluded(path)
                    || Self.isNeverRead(folder: path, in: browsers) {
                    _ = fts_set(tree, node, FTS_SKIP)
                }
                continue
            }
            if info.st_flags & (Self.datalessFlag | Self.restrictedFlag) != 0 || isExcluded(path)
                || Self.isNeverRead(file: path, in: browsers) { continue }
            if !visit(path, info) { return false }
        }
        return true
    }

    // MARK: What's never read

    /// Folders of browsers' own data, where history, cookies and passwords live.
    private static let browserFolders = [
        "/Library/Application Support/Google/Chrome", "/Library/Application Support/BraveSoftware",
        "/Library/Application Support/Microsoft Edge", "/Library/Application Support/Firefox",
        "/Library/Application Support/Arc", "/Library/Application Support/Vivaldi",
        "/Library/Application Support/Chromium", "/Library/Application Support/com.operasoftware",
        "/Library/Safari", "/Library/Containers/com.apple.Safari", "/Library/Cookies",
    ]
    private static let privateNames: Set<String> = [
        "history", "history-journal", "history.db", "history.db-wal", "cookies", "cookies-journal", "cookies.sqlite",
        "cookies.binarycookies", "login data", "login data-journal", "login data for account", "web data",
        "web data-journal", "top sites", "visited links", "shortcuts", "key4.db", "logins.json", "places.sqlite",
        "places.sqlite-wal", "formhistory.sqlite", "form values", "bookmarks", "bookmarks.plist", "downloads.plist",
        "sessionstore.jsonlz4",
    ]

    private static let sessionFolders: Set<String> = ["Sessions", "Session Storage", "sessionstore-backups"]
    /// macOS's own indexes and local snapshots.
    private static let systemFolders: Set<String> = [
        ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100", ".MobileBackups", ".TemporaryItems",
        ".Trashes.noindex", "Backups.backupdb",
    ]

    /// Searching a path is slow next to looking at its name, so it's only done for a name that's private.
    private static func isInBrowserFolder(_ path: String, _ others: [String]) -> Bool {
        browserFolders.contains { path.contains($0) } || others.contains { begins(path, with: $0 + "/") }
    }

    private static func name(of path: String) -> String {
        path.withCString { start in
            String(cString: strrchr(start, Int32(UInt8(ascii: "/"))).map { UnsafePointer($0) + 1 } ?? start)
        }
    }

    private static func trimmed(_ path: String) -> String {
        var path = path
        while path.utf8.count > 1, path.utf8.last == UInt8(ascii: "/") { path.removeLast() }
        return path
    }

    /// History, cookies, saved passwords, form data and sessions are skipped by name: HealthyPaws never opens them.
    static func isNeverRead(file path: String, in browsers: [String] = []) -> Bool {
        privateNames.contains(name(of: path).lowercased()) && isInBrowserFolder(path, browsers)
    }

    /// The same for a path that wasn't come to by walking: it may be inside a folder that's never read.
    static func isPrivate(_ path: String, in browsers: [String] = []) -> Bool {
        isNeverRead(file: path, in: browsers)
            || (sessionFolders.contains { path.contains("/\($0)/") } && isInBrowserFolder(path, browsers))
    }

    static func isNeverRead(folder path: String, in browsers: [String] = []) -> Bool {
        let name = name(of: path)
        if sessionFolders.contains(name) { return isInBrowserFolder(path, browsers) }
        return systemFolders.contains(name) || path == "/private/var/vm"
    }
}
