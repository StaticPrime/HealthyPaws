import Foundation

/// Who macOS lets watch or control the Mac, from its own records of what's been allowed. Reading them needs Full Disk
/// Access, and they're only read (see `LeftoverPermission` for the one thing that changes them).
public enum PrivacyCheck {
    /// The grants in these databases, with who holds each looked up. `locate` finds an app from its bundle identifier.
    /// `unread` is the databases that are there but couldn't be read.
    public static func grants(databases: [String], locate: (String) -> String?,
                              read: (String) -> CodeSignature = { CodeSignature.read($0) })
        -> (grants: [PrivacyGrant], unread: [String]) {
        var rows: [(access: PrivacyGrant.Access, client: String, isPath: Bool)] = []
        var unread: [String] = []
        let services = Dictionary(uniqueKeysWithValues: PrivacyGrant.Access.allCases.flatMap { access in
            access.services.map { ($0, access) }
        })
        for path in databases {
            do {
                let database = try SQLiteDatabase(reading: URL(fileURLWithPath: path))
                // 2 is allowed, and 3 allowed in part.
                try database.query("SELECT service, client, client_type FROM access WHERE auth_value >= 2", []) { row in
                    guard let service = row.text(0), let access = services[service], let client = row.text(1) else { return }
                    rows.append((access, client, row.int(2) == 1 || client.hasPrefix("/")))
                }
            } catch {
                if FileManager.default.fileExists(atPath: path) { unread.append(path) }
            }
        }
        var seen = Set<String>()
        let grants = rows.compactMap { row -> PrivacyGrant? in
            guard seen.insert(row.access.rawValue + "|" + row.client).inserted else { return nil }
            let path = row.isPath ? row.client : locate(row.client).flatMap { LeftoverPermission.isStandIn($0) ? nil : $0 }
            let name = path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? row.client
            var grant = PrivacyGrant(access: row.access, client: row.client, name: name, path: path)
            if let path, FileManager.default.fileExists(atPath: path) {
                let signature = read(path)
                grant.signature = signature
                if !signature.isVerified, signature.signer != .unreadable {
                    grant.concerns = StartupCheck.concerns(of: signature)
                    if row.access.isWatching, signature.signer != .revoked { grant.concerns.append(.unverifiedWatcher) }
                }
            } else if !row.client.hasPrefix("com.apple.") {
                grant.concerns = [.notInstalled]
            }
            return grant
        }
        return (grants.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, unread)
    }
}
