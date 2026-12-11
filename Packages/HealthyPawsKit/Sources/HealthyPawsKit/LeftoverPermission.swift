import Foundation

/// A permission macOS still holds for an app that's no longer on the Mac, which System Settings doesn't show. macOS takes
/// one back only by the app's bundle identifier, and only while it can find an app with that identifier, so an empty
/// stand-in is put in HealthyPaws' own folder for the moment it takes. This can only take a permission away.
public enum LeftoverPermission {
    /// A stand-in that's still there, after a crash say, isn't the app come back.
    static let standInName = "HealthyPaws Stand-in.app"

    /// Whether it can be removed: it's an app's, and the app is gone. What macOS records by path, such as a
    /// command-line tool, can't be taken back this way, and Apple's are left alone.
    public static func canRemove(_ grant: PrivacyGrant) -> Bool {
        grant.concerns.contains(.notInstalled) && isIdentifier(grant.client)
    }

    /// A bundle identifier that's safe to hand to macOS's reset, which without one would reset every app.
    static func isIdentifier(_ client: String) -> Bool {
        !client.hasPrefix("com.apple.")
            && client.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil
    }

    public static func isStandIn(_ path: String) -> Bool {
        (path as NSString).lastPathComponent == standInName
    }

    /// The names `tccutil` knows these permissions by.
    static func services(_ access: PrivacyGrant.Access) -> [String] {
        access.services.map { $0.replacingOccurrences(of: "kTCCService", with: "") }
    }

    /// Takes back what `client` holds for `access`. `folder` is HealthyPaws' own, where the stand-in goes. `locate`
    /// finds an app by its identifier, `register` tells macOS of one, and `reset` has macOS reset one permission for one
    /// identifier. Returns what went wrong, or nil once macOS has taken it.
    public static func remove(_ access: PrivacyGrant.Access, from client: String, in folder: URL,
                              locate: (String) -> String?, register: (URL) -> Void,
                              reset: (_ service: String, _ client: String) -> Bool) -> String? {
        guard isIdentifier(client) else { return "HealthyPaws can’t remove this one." }
        if let path = locate(client), !isStandIn(path), FileManager.default.fileExists(atPath: path) {
            return "The app is on this Mac after all, so nothing was removed. You can change this in System Settings."
        }
        let standIn = folder.appendingPathComponent(standInName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: standIn) }
        do {
            try makeStandIn(for: client, at: standIn)
        } catch {
            return "It couldn’t be removed: \(error.localizedDescription)"
        }
        register(standIn)
        // Every one of them, even when one fails.
        let failed = services(access).filter { !reset($0, client) }
        return failed.isEmpty ? nil : "macOS wouldn’t remove it."
    }

    private static func makeStandIn(for client: String, at app: URL) throws {
        let files = FileManager.default
        try? files.removeItem(at: app)
        let programs = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try files.createDirectory(at: programs, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": client, "CFBundleExecutable": "Stand-in",
                                   "CFBundlePackageType": "APPL", "LSBackgroundOnly": true]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        let program = programs.appendingPathComponent("Stand-in")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: program)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    }
}
