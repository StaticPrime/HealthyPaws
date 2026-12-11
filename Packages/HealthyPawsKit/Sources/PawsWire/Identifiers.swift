// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Where HealthyPaws' programs and their shared folders are, by name.
public enum PawsIdentifiers {
    /// The team that signs this build, from the Info.plist of the program asking.
    public static let team = Bundle.main.object(forInfoDictionaryKey: "PawsTeamID") as? String ?? "PNQZ3UU9R9"
    public static let app = "com.pugglesoft.HealthyPaws"
    public static let helper = "com.pugglesoft.HealthyPaws.Helper"
    public static let engine = "com.pugglesoft.HealthyPaws.Engine"
    public static let scanner = "com.pugglesoft.HealthyPaws.Scanner"
    public static let updater = "com.pugglesoft.HealthyPaws.Updater"
    /// The folder the definitions are kept in, which only HealthyPaws' programs may use.
    public static var appGroup: String { "\(team).com.pugglesoft.HealthyPaws" }

    public static func definitionsFolder() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Definitions", isDirectory: true)
    }

    /// The community rules, beside the definitions.
    public static func rulesFolder() -> URL? {
        definitionsFolder()?.deletingLastPathComponent().appendingPathComponent("Rules", isDirectory: true)
    }
}
