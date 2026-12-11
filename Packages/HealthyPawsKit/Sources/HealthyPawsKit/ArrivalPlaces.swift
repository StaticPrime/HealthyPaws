import Foundation

/// Where files arrive, or get passed on from: downloads, mail and message attachments, other disks and network shares,
/// and folders a cloud service syncs. It's where other systems' malware is looked for, unless someone asks for the whole
/// Mac.
public struct ArrivalPlaces: Sendable, Equatable {
    public let folders: [String]

    public init(folders: [String]) {
        self.folders = folders.map(TreeWalker.usualPath)
    }

    /// The places on this Mac. `downloads` are the folders browsers save to, and `disks` the other disks attached.
    public init(home: String, downloads: [String] = [], disks: [String] = []) {
        var folders = [
            "Downloads", "Public",
            "Library/Mail", "Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
            "Library/Messages/Attachments",
            "Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media",
            "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram",
            // iCloud Drive, and the other services' folders.
            "Library/Mobile Documents", "Library/CloudStorage", "Dropbox",
        ].map { home + "/" + $0 }
        // Desktop and Documents too, when iCloud Drive syncs them.
        for path in [home + "/Desktop", home + "/Documents"] {
            let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isUbiquitousItemKey])
            if values?.isUbiquitousItem == true { folders.append(path) }
        }
        self.init(folders: folders + downloads + disks)
    }

    /// Where programs live. What's marked as downloaded in them came with an app, not by itself.
    private static let installed = ["/Applications/", "/Library/", "/usr/", "/opt/", "/System/"]

    public func holds(_ path: String) -> Bool {
        if folders.contains(where: { ProtectionFilter.holds($0, path) }) { return true }
        // A file macOS marked as downloaded arrived, wherever it was put since.
        return !Self.installed.contains(where: path.hasPrefix) && ScanRun.app(holding: path) == nil
            && ProtectionFilter.isDownloaded(path)
    }
}
