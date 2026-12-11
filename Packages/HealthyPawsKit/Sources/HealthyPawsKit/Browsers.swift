import Foundation

/// A web browser on this Mac, and where it keeps what it downloads, caches and adds to itself.
public struct Browser: Codable, Sendable, Equatable, Identifiable {
    /// Its bundle identifier.
    public var id: String
    public var name: String
    public var appPath: String
    /// Its profile and cache folders that are there.
    public var folders: [String]
    /// Where it saves downloads, when that isn't the usual Downloads folder.
    public var downloads: [String]

    public init(id: String, name: String, appPath: String, folders: [String] = [], downloads: [String] = []) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.folders = folders
        self.downloads = downloads
    }
}

/// Finds the browsers on this Mac. One built on Chromium names its folder inside its app, so a new one is covered
/// without an update; the rest come from a short table.
public enum Browsers {
    private enum Engine { case chromium, firefox, safari }

    private struct Known {
        var engine: Engine
        /// In the home folder.
        var profile: [String]
        var cache: [String]
    }

    private static func chromium(_ name: String) -> Known {
        Known(engine: .chromium, profile: ["Library/Application Support/" + name], cache: ["Library/Caches/" + name])
    }

    private static func firefox(_ name: String, _ cache: String? = nil) -> Known {
        Known(engine: .firefox, profile: ["Library/Application Support/" + name],
              cache: ["Library/Caches/" + (cache ?? name)])
    }

    private static let known: [String: Known] = [
        "com.apple.Safari": Known(engine: .safari,
                                  profile: ["Library/Safari", "Library/Containers/com.apple.Safari/Data/Library/Safari"],
                                  cache: ["Library/Caches/com.apple.Safari",
                                          "Library/Containers/com.apple.Safari/Data/Library/Caches"]),
        "com.google.Chrome": chromium("Google/Chrome"),
        "com.google.Chrome.beta": chromium("Google/Chrome Beta"),
        "com.google.Chrome.dev": chromium("Google/Chrome Dev"),
        "com.google.Chrome.canary": chromium("Google/Chrome Canary"),
        "com.brave.Browser": chromium("BraveSoftware/Brave-Browser"),
        "com.brave.Browser.beta": chromium("BraveSoftware/Brave-Browser-Beta"),
        "com.brave.Browser.nightly": chromium("BraveSoftware/Brave-Browser-Nightly"),
        "com.microsoft.edgemac": chromium("Microsoft Edge"),
        "com.microsoft.edgemac.Beta": chromium("Microsoft Edge Beta"),
        "com.operasoftware.Opera": chromium("com.operasoftware.Opera"),
        "com.vivaldi.Vivaldi": chromium("Vivaldi"),
        "company.thebrowser.Browser": Known(engine: .chromium, profile: ["Library/Application Support/Arc"],
                                            cache: ["Library/Caches/Arc"]),
        "org.chromium.Chromium": chromium("Chromium"),
        "org.mozilla.firefox": firefox("Firefox"),
        "org.mozilla.firefoxdeveloperedition": firefox("Firefox"),
        "org.mozilla.nightly": firefox("Firefox"),
        "org.mozilla.librewolf": firefox("librewolf"),
        "io.gitlab.librewolf-community.librewolf": firefox("librewolf"),
        "net.waterfox.waterfox": firefox("Waterfox"),
        "app.zen-browser.zen": firefox("zen"),
        "org.torproject.torbrowser": firefox("TorBrowser-Data"),
        "one.ablaze.floorp": firefox("Floorp"),
        "com.duckduckgo.macos.browser": Known(engine: .safari,
                                              profile: ["Library/Containers/com.duckduckgo.macos.browser/Data/Library/Application Support"],
                                              cache: ["Library/Containers/com.duckduckgo.macos.browser/Data/Library/Caches"]),
        "com.kagi.kagimacOS": Known(engine: .safari, profile: ["Library/Application Support/Orion"],
                                    cache: ["Library/Caches/com.kagi.kagimacOS"]),
    ]

    public static func installed(home: String, applications: [String]) -> [Browser] {
        var found: [Browser] = []
        for folder in applications {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                guard let browser = browser(at: folder + "/" + name, home: home),
                      !found.contains(where: { $0.id == browser.id }) else { continue }
                found.append(browser)
            }
        }
        // Safari lives on macOS's own volume.
        if !found.contains(where: { $0.id == "com.apple.Safari" }),
           let safari = browser(at: "/System/Cryptexes/App/System/Applications/Safari.app", home: home) {
            found.append(safari)
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func browser(at app: String, home: String) -> Browser? {
        guard let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist"),
              let id = info["CFBundleIdentifier"] as? String else { return nil }
        let entry: Known
        if let listed = known[id] {
            entry = listed
        } else if let folder = info["CrProductDirName"] as? String, !folder.isEmpty, !folder.contains(".."),
                  opensWebPages(info) {
            entry = chromium(folder)
        } else {
            return nil
        }
        func present(_ paths: [String]) -> [String] {
            paths.map { home + "/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }
        }
        let profiles = present(entry.profile)
        let downloads: [String] = switch entry.engine {
        case .chromium: profiles.flatMap(chromiumDownloads)
        case .firefox: profiles.flatMap(firefoxDownloads)
        case .safari: id == "com.apple.Safari" ? safariDownloads(home: home) : []
        }
        let name = (info["CFBundleDisplayName"] ?? info["CFBundleName"]) as? String
            ?? ((app as NSString).lastPathComponent as NSString).deletingPathExtension
        return Browser(id: id, name: name, appPath: app, folders: profiles + present(entry.cache),
                       downloads: usable(downloads, home: home))
    }

    private static func opensWebPages(_ info: NSDictionary) -> Bool {
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        return types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains("https") == true
            || ($0["CFBundleURLSchemes"] as? [String])?.contains("http") == true }
    }

    /// A chosen download folder that's worth watching by itself: not the whole home folder or disk.
    private static func usable(_ folders: [String], home: String) -> [String] {
        var seen = Set<String>()
        return folders.map { ($0 as NSString).expandingTildeInPath }.map(TreeWalker.usualPath).filter { path in
            path.hasPrefix("/") && path != "/" && path != home && path != "/Users" && path != home + "/Library"
                && path != home + "/Downloads" && seen.insert(path).inserted
        }
    }

    // Only the download folder is taken from a browser's settings.

    static func chromiumDownloads(profile: String) -> [String] {
        let profiles = ((try? FileManager.default.contentsOfDirectory(atPath: profile)) ?? [])
            .filter { $0 == "Default" || $0.hasPrefix("Profile ") }
        return profiles.compactMap { name in
            guard let data = FileManager.default.contents(atPath: "\(profile)/\(name)/Preferences"),
                  let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let download = settings["download"] as? [String: Any] else { return nil }
            return download["default_directory"] as? String
        }
    }

    static func firefoxDownloads(profile root: String) -> [String] {
        let profiles = (try? FileManager.default.contentsOfDirectory(atPath: root + "/Profiles")) ?? []
        let prefix = "user_pref(\"browser.download.dir\", \""
        return profiles.compactMap { name in
            guard let text = try? String(contentsOfFile: "\(root)/Profiles/\(name)/prefs.js", encoding: .utf8),
                  let line = text.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
                  let end = line.range(of: "\");", options: .backwards) else { return nil }
            return String(line[line.index(line.startIndex, offsetBy: prefix.count) ..< end.lowerBound])
        }
    }

    private static func safariDownloads(home: String) -> [String] {
        ["Library/Containers/com.apple.Safari/Data/Library/Preferences/com.apple.Safari.plist",
         "Library/Preferences/com.apple.Safari.plist"]
            .compactMap { NSDictionary(contentsOfFile: home + "/" + $0)?["DownloadsPath"] as? String }
    }
}
