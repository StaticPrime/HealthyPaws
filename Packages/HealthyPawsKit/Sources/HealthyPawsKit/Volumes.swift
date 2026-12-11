import Foundation

/// The disks attached to the Mac, besides the one it runs from.
public enum Volumes {
    public struct Volume: Sendable, Equatable {
        public var path: String
        public var isNetwork: Bool
    }

    public static func attached() -> [Volume] {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return [] }
        defer { free(list) }
        return (0 ..< Int(count)).compactMap { index in
            var entry = list[index]
            let path = withUnsafeBytes(of: &entry.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let type = withUnsafeBytes(of: &entry.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let flags = Int32(bitPattern: entry.f_flags)
            guard isScannable(path: path, type: type, flags: flags) else { return nil }
            return Volume(path: path, isNetwork: flags & MNT_LOCAL == 0)
        }
    }

    static func isScannable(path: String, type: String, flags: Int32) -> Bool {
        // The startup disk (scanned as a whole), macOS's own volumes, simulators, and what isn't a disk at all.
        if path == "/" || ["devfs", "autofs", "nullfs", "fdesc", "synthfs", "lifs-union"].contains(type) { return false }
        let own = ["/System/", "/private/var/", "/Library/Developer/", "/dev", "/Volumes/Recovery"]
        // Disk images are attached under the temporary folders too, some of them by malware.
        if own.contains(where: { path.hasPrefix($0) }), !path.hasPrefix("/private/var/folders/") { return false }
        // Time Machine's backups and snapshots of other volumes.
        if flags & MNT_SNAPSHOT != 0 || path.contains(".timemachine") { return false }
        if FileManager.default.fileExists(atPath: path + "/Backups.backupdb")
            || FileManager.default.fileExists(atPath: path + "/backup_manifest.plist") { return false }
        return true
    }
}
