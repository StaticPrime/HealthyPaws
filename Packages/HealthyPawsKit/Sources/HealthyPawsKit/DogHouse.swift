import Foundation
import Security

/// Moving, restoring and deleting what only an administrator may. Everything it moves goes into a folder only the
/// system can read or change, so nothing running as the person can tamper with it, or redirect where it goes.
public protocol AdministratorFiles: Sendable {
    /// Moves a file or folder to `destination`, in the administrator's folder, having first stopped the launchd
    /// `service` it starts, such as `system/com.example.daemon`, when there is one.
    func take(_ source: String, to destination: String, stopping service: String?) throws
    /// Moves it back, with its owner and permissions.
    func giveBack(_ stored: String, to original: String, user: uid_t, group: gid_t, mode: mode_t) throws
    func delete(_ stored: String) throws
}

/// The quarantine: where flagged files wait, unable to run, until someone restores or deletes them.
public final class DogHouse: @unchecked Sendable {
    public struct Problem: LocalizedError, Equatable, Sendable {
        public var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// What's remembered about one item, so it goes back exactly as it was.
    struct Entry: Codable, Sendable {
        var id: UUID
        var originalPath: String
        var storedPath: String
        var name: String
        var source: DetectionSource
        var date: Date
        var size: Int64
        var isFolder: Bool
        var mode: UInt16
        var user: UInt32
        var group: UInt32
        var flags: UInt32
        var hash: String?
        var needsAdministrator: Bool

        var item: DogHouseItem {
            DogHouseItem(id: id, originalPath: originalPath, name: name, source: source, date: date, size: size,
                         isFolder: isFolder, needsAdministrator: needsAdministrator)
        }
    }

    public let folder: URL
    /// Where items only an administrator may move are kept.
    public static let administratorFolder = "/Library/Application Support/HealthyPaws/Dog House.noindex"

    private let store: PawsStore
    private let administrator: AdministratorFiles?
    private let lock = NSLock()

    public init(folder: URL, store: PawsStore, administrator: AdministratorFiles?) {
        self.folder = folder
        self.store = store
        self.administrator = administrator
    }

    public func items() throws -> [DogHouseItem] { try store.dogHouseEntries().map(\.item) }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // A link here would send quarantined files somewhere else.
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw Problem("The Dog House’s folder isn’t what it should be, so nothing was moved.")
        }
        chmod(folder.path, 0o700)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: What may be moved

    /// Why `path` mustn't be moved, or nil when it may be.
    public static func reasonToRefuse(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let path = TreeWalker.usualPath(path)
        let parts = path.split(separator: "/")
        let essential: Set<String> = [home, "/Applications", "/Library", "/Users", "/Users/Shared",
                                      "/Library/LaunchAgents", "/Library/LaunchDaemons", "/Library/Application Support",
                                      home + "/Library", home + "/Desktop", home + "/Documents", home + "/Downloads",
                                      home + "/Library/LaunchAgents", home + "/Library/Application Support"]
        if parts.count < 2 || essential.contains(path) || parts.contains("..")
            || (parts.first == "Volumes" && parts.count < 3) {
            return "It’s a folder your Mac needs."
        }
        if path.hasPrefix("/System/") || ["/usr/bin/", "/usr/lib/", "/usr/sbin/", "/bin/", "/sbin/"]
            .contains(where: { path.hasPrefix($0) }) { return "It’s part of macOS." }
        var info = stat()
        guard lstat(path, &info) == 0 else { return "It’s no longer there." }
        if info.st_flags & 0x0008_0000 != 0 { return "macOS protects it." }
        if info.st_mode & S_IFMT == S_IFLNK { return "It’s a link, not a file." }
        var volume = statfs()
        if statfs(path, &volume) == 0, volume.f_flags & UInt32(MNT_RDONLY) != 0 {
            return "It’s on a disk that can’t be changed. Eject the disk, and don’t open what’s on it."
        }
        if isSignedByApple(path) { return "Apple signed it, so it’s part of macOS or one of Apple’s apps." }
        return nil
    }

    static func isSignedByApple(_ path: String) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement)
            == errSecSuccess
    }

    // MARK: In

    /// Moves a file or an app to the Dog House. With `mayAsk` false, nothing is moved that would need an
    /// administrator's password. A launch daemon's `service` is stopped by the same administrator's move, which is the
    /// only way one is moved.
    @discardableResult
    public func take(_ path: String, name: String, source: DetectionSource, date: Date = Date(),
                     mayAsk: Bool = true, stopping service: String? = nil) throws -> DogHouseItem {
        lock.lock()
        defer { lock.unlock() }
        let path = TreeWalker.usualPath(path)
        if let reason = Self.reasonToRefuse(path) {
            throw Problem("\((path as NSString).lastPathComponent) wasn’t moved. \(reason)")
        }
        try prepare()
        var info = stat()
        guard lstat(path, &info) == 0 else { throw Problem("It’s no longer there.") }
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        let id = UUID()
        var entry = Entry(id: id, originalPath: path, storedPath: folder.appendingPathComponent(id.uuidString).path,
                          name: name, source: source, date: date,
                          size: isFolder ? Self.size(of: path) : Int64(info.st_size), isFolder: isFolder,
                          mode: info.st_mode & 0o7777, user: info.st_uid, group: info.st_gid, flags: info.st_flags,
                          hash: isFolder ? nil : FileHash.of(path: path), needsAdministrator: false)

        // A locked file can't be moved until it's unlocked. The lock goes back only if it was taken off: setting a
        // file's flags counts as a change to it, which would have automatic protection look at it again, forever.
        let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
        let unlocked = info.st_flags & locks != 0 && lchflags(path, info.st_flags & ~locks) == 0
        var whole = true
        do {
            whole = try Self.move(path, to: entry.storedPath)
        } catch {
            guard mayAsk, let administrator, Self.administratorMayMove(path) else {
                if unlocked { _ = lchflags(path, info.st_flags) }
                throw Problem("\((path as NSString).lastPathComponent) couldn’t be moved: \(error.localizedDescription)")
            }
            entry.needsAdministrator = true
            entry.storedPath = Self.administratorFolder + "/" + id.uuidString
            try administrator.take(path, to: entry.storedPath, stopping: service)
        }
        // Nothing in the Dog House can run: a file loses all but reading, a folder can't even be gone into.
        if !entry.needsAdministrator { chmod(entry.storedPath, isFolder ? 0o000 : 0o400) }
        try store.saveDogHouse(entry)
        guard whole else {
            throw Problem("\((path as NSString).lastPathComponent) is in the Dog House, but not all of the original could be "
                          + "removed. Delete what’s left at \(path) yourself.")
        }
        return entry.item
    }

    /// An administrator's move is only for what the person couldn't have swapped for something else: every folder above
    /// it belongs to the system.
    static func administratorMayMove(_ path: String) -> Bool {
        var parent = (path as NSString).deletingLastPathComponent
        while !parent.isEmpty {
            var info = stat()
            guard lstat(parent, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == 0,
                  info.st_mode & S_IWOTH == 0 else { return false }
            if parent == "/" { return true }
            parent = (parent as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Moves a file or folder. Returns false when it got there but not all of the original could be removed.
    private static func move(_ source: String, to destination: String) throws -> Bool {
        if renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 { return true }
        guard errno == EXDEV else { throw Problem(String(cString: strerror(errno))) }
        return try copyThenRemove(source, to: destination)
    }

    /// Between volumes a move is a copy with everything the original has, then its removal. A folder's removal can fail
    /// part way, so once it has begun the copy is never thrown away: it may be the only whole one.
    static func copyThenRemove(_ source: String, to destination: String) throws -> Bool {
        guard access((source as NSString).deletingLastPathComponent, W_OK) == 0 else {
            throw Problem(String(cString: strerror(errno)))
        }
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_EXCL)
        guard copyfile(source, destination, nil, flags) == 0 else {
            let reason = String(cString: strerror(errno))
            unlock(destination)
            try? FileManager.default.removeItem(atPath: destination)
            throw Problem(reason)
        }
        unlock(source)
        do {
            try FileManager.default.removeItem(atPath: source)
        } catch {
            // A single file is removed or it isn't, so then it's all still there and the copy isn't needed.
            var info = stat()
            guard lstat(source, &info) == 0, info.st_mode & S_IFMT != S_IFDIR else { return false }
            unlock(destination)
            try? FileManager.default.removeItem(atPath: destination)
            throw Problem(error.localizedDescription)
        }
        return true
    }

    /// Takes the locks off a file, or off a folder and what's in it, so that all of it can be removed.
    private static func unlock(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return }
        let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
        if info.st_flags & locks != 0 { _ = lchflags(path, info.st_flags & ~locks) }
        guard info.st_mode & S_IFMT == S_IFDIR else { return }
        if info.st_mode & S_IRWXU != S_IRWXU { _ = lchmod(path, info.st_mode & 0o7777 | S_IRWXU) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] { unlock(path + "/" + name) }
    }

    private static func size(of folder: String) -> Int64 {
        var total: Int64 = 0
        TreeWalker().walk(folder) { _, info in
            total += Int64(info.st_size)
            return true
        }
        return total
    }

    // MARK: Out

    private func entry(_ id: UUID) throws -> Entry {
        guard let entry = try store.dogHouseEntries().first(where: { $0.id == id }) else {
            throw Problem("It’s no longer in the Dog House.")
        }
        return entry
    }

    /// Puts an item back exactly where and as it was. Returns what was restored, and its hash when it's a file.
    @discardableResult
    public func restore(_ id: UUID) throws -> (item: DogHouseItem, hash: String?) {
        lock.lock()
        defer { lock.unlock() }
        let entry = try entry(id)
        let name = (entry.originalPath as NSString).lastPathComponent
        var info = stat()
        if lstat(entry.originalPath, &info) == 0 {
            throw Problem("\(name) wasn’t restored: something else is at its old place now.")
        }
        let parent = (entry.originalPath as NSString).deletingLastPathComponent
        if entry.needsAdministrator {
            guard let administrator else { throw Problem("An administrator is needed to restore \(name).") }
            try administrator.giveBack(entry.storedPath, to: entry.originalPath, user: entry.user, group: entry.group,
                                       mode: entry.mode)
        } else {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
            chmod(entry.storedPath, entry.isFolder ? 0o700 : 0o600)
            do {
                // What's left in the Dog House's own folder, if anything, is cleared away: the whole one is back.
                if try !Self.move(entry.storedPath, to: entry.originalPath) {
                    Self.unlock(entry.storedPath)
                    try? FileManager.default.removeItem(atPath: entry.storedPath)
                }
            } catch {
                chmod(entry.storedPath, entry.isFolder ? 0o000 : 0o400)
                throw error
            }
            chmod(entry.originalPath, mode_t(entry.mode))
            if entry.flags & UInt32(UF_IMMUTABLE | UF_APPEND | UF_HIDDEN) != 0 {
                _ = lchflags(entry.originalPath, entry.flags)
            }
        }
        try store.removeDogHouse(id: id)
        return (entry.item, entry.hash)
    }

    /// Removes an item for good.
    public func delete(_ id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        let entry = try entry(id)
        if entry.needsAdministrator {
            guard let administrator else { throw Problem("An administrator is needed to delete it.") }
            try administrator.delete(entry.storedPath)
        } else if FileManager.default.fileExists(atPath: entry.storedPath) {
            // Only ever what's in the Dog House's own folder.
            guard (entry.storedPath as NSString).deletingLastPathComponent == folder.path else {
                throw Problem("The Dog House’s records don’t match its folder, so nothing was deleted.")
            }
            chmod(entry.storedPath, entry.isFolder ? 0o700 : 0o600)
            Self.unlock(entry.storedPath)
            try FileManager.default.removeItem(atPath: entry.storedPath)
        }
        try store.removeDogHouse(id: id)
    }

    /// Deletes what has been in the Dog House longer than `days`, except what would ask for a password.
    public func empty(olderThan days: Int, now: Date = Date()) {
        guard days > 0, let entries = try? store.dogHouseEntries() else { return }
        let limit = now.addingTimeInterval(-Double(days) * 24 * 60 * 60)
        for entry in entries where entry.date < limit && !entry.needsAdministrator { try? delete(entry.id) }
    }
}
