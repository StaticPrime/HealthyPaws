import Darwin
import Foundation

/// Whether each app is what its developer signed, and whether it got past macOS's own check by being let through.
public enum AppTrust {
    /// The apps in these folders, and in the folders directly in them.
    public static func apps(in folders: [String]) -> [String] {
        var found: [String] = []
        for folder in folders {
            for name in StartupCheck.names(folder) {
                let path = folder + "/" + name
                if name.hasSuffix(".app") {
                    found.append(path)
                } else {
                    found += StartupCheck.names(path).filter { $0.hasSuffix(".app") }.map { path + "/" + $0 }
                }
            }
        }
        return found
    }

    /// `read` is how the signature is had: the Helper keeps the thorough ones, which take a while.
    public static func record(of app: String, read: (String) -> CodeSignature) -> AppRecord {
        let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
        let signature = read(app)
        var concerns = StartupCheck.concerns(of: signature)
        if !signature.isVerified, wasLetThrough(app) { concerns.append(.openedAnyway) }
        let name = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
        return AppRecord(name: name, path: app, version: info?["CFBundleShortVersionString"] as? String ?? "",
                         signature: signature, concerns: concerns)
    }

    /// macOS marks what was downloaded, and notes on the mark that it was allowed to open.
    static func wasLetThrough(_ path: String) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = getxattr(path, "com.apple.quarantine", &buffer, buffer.count, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return false }
        let flags = String(decoding: buffer.prefix(length), as: UTF8.self).prefix { $0 != ";" }
        return UInt32(flags, radix: 16).map { $0 & 0x0040 != 0 } ?? false
    }
}
