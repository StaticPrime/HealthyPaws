import Foundation

/// The Mac's own malware rules, which macOS keeps up to date. HealthyPaws reads them where they are.
public struct AppleRules: Sendable, Equatable {
    public var version: String
    public var folder: URL

    public static let fileNames = ["XProtect.yara", "XPScripts.yr"]

    /// Where macOS keeps them.
    public static let bundles = ["/var/protected/xprotect/XProtect.bundle",
                                 "/Library/Apple/System/Library/CoreServices/XProtect.bundle"]

    /// The newest copy on this Mac.
    public static func newest(in bundles: [String] = bundles) -> AppleRules? {
        bundles.compactMap { path -> AppleRules? in
            let contents = URL(fileURLWithPath: path).appendingPathComponent("Contents")
            guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")),
                  let version = info["CFBundleShortVersionString"] as? String,
                  FileManager.default.isReadableFile(atPath: contents.appendingPathComponent("Resources/XProtect.yara").path)
            else { return nil }
            return AppleRules(version: version, folder: contents.appendingPathComponent("Resources"))
        }
        .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }

    /// Each file's rules, by file name.
    public func sources() -> [String: String] {
        var sources: [String: String] = [:]
        for name in Self.fileNames {
            if let text = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) {
                sources[name] = text
            }
        }
        return sources
    }
}
