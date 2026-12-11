import Foundation

/// What's been added to browsers: add-ons, the programs add-ons can start, and rules set over the browser. Only the
/// files that say what's installed are read: never history, cookies, saved passwords, form data or sessions.
public enum BrowserAddOns {
    public static func entries(_ browsers: [Browser], places: HealthPlaces) -> [StartupEntry] {
        var found: [StartupEntry] = []
        for browser in browsers {
            for root in browser.folders where root.contains("/Library/Application Support/") {
                found += chromium(root, browser: browser.name, places: places) + firefox(root, browser: browser.name)
            }
            found += policies(browser, places: places)
        }
        // Mozilla's browsers share where helper programs are listed.
        if browsers.contains(where: { $0.folders.contains { $0.hasSuffix("/Firefox") } }) {
            for folder in [places.home + "/Library/Application Support/Mozilla", places.library + "/Application Support/Mozilla"] {
                found += nativeHelpers(folder + "/NativeMessagingHosts", browser: "Firefox")
            }
        }
        found += safari(places)
        var seen = Set<String>()
        return found.filter { seen.insert($0.kind.rawValue + $0.name + ($0.detail ?? "") + ($0.program ?? "")).inserted }
    }

    // MARK: Chromium and the browsers built on it

    private static func chromium(_ root: String, browser: String, places: HealthPlaces) -> [StartupEntry] {
        let profiles = StartupCheck.names(root).filter { $0 == "Default" || $0.hasPrefix("Profile ") }
        guard !profiles.isEmpty else { return [] }
        var found: [StartupEntry] = []
        for profile in profiles {
            let folder = "\(root)/\(profile)/Extensions"
            for id in StartupCheck.names(folder) where id != "Temp" {
                guard let version = StartupCheck.names("\(folder)/\(id)").last else { continue }
                let path = "\(folder)/\(id)/\(version)"
                guard let manifest = json(path + "/manifest.json"), manifest["theme"] == nil else { continue }
                found.append(StartupEntry(kind: .browserExtension, name: name(in: manifest, at: path) ?? id,
                                          path: "\(folder)/\(id)", detail: browser))
            }
        }
        // Chrome keeps what's installed for everyone in /Library/Google, others under Application Support.
        let part = root.components(separatedBy: "/Library/Application Support/").last ?? ""
        let shared = [places.library + "/Application Support/" + part, places.library + "/" + part]
        for folder in [root] + shared {
            for file in StartupCheck.names(folder + "/External Extensions") where file.hasSuffix(".json") {
                found.append(StartupEntry(kind: .browserExtension, name: (file as NSString).deletingPathExtension,
                                          path: folder + "/External Extensions/" + file, detail: browser,
                                          concerns: [.fromOutside]))
            }
            found += nativeHelpers(folder + "/NativeMessagingHosts", browser: browser)
        }
        return found
    }

    /// A name written as `__MSG_key__` is looked up in the add-on's own languages.
    private static func name(in manifest: [String: Any], at folder: String) -> String? {
        guard let name = manifest["name"] as? String else { return nil }
        guard name.hasPrefix("__MSG_"), name.hasSuffix("__") else { return name }
        let key = String(name.dropFirst(6).dropLast(2)).lowercased()
        for language in [manifest["default_locale"] as? String, "en", "en_US"].compactMap({ $0 }) {
            let messages = json("\(folder)/_locales/\(language)/messages.json") ?? [:]
            if let entry = messages.first(where: { $0.key.lowercased() == key })?.value as? [String: Any],
               let message = entry["message"] as? String {
                return message
            }
        }
        return nil
    }

    private static func nativeHelpers(_ folder: String, browser: String) -> [StartupEntry] {
        StartupCheck.names(folder).filter { $0.hasSuffix(".json") }.compactMap { file in
            let path = folder + "/" + file
            guard let manifest = json(path), let program = manifest["path"] as? String else { return nil }
            var entry = StartupCheck.command([program], kind: .nativeHelper,
                                             name: manifest["name"] as? String ?? (file as NSString).deletingPathExtension,
                                             path: path)
            entry.detail = browser
            return entry
        }
    }

    // MARK: Firefox and the browsers built on it

    private static func firefox(_ root: String, browser: String) -> [StartupEntry] {
        StartupCheck.names(root + "/Profiles").flatMap { profile -> [StartupEntry] in
            let file = "\(root)/Profiles/\(profile)/extensions.json"
            let addons = json(file)?["addons"] as? [[String: Any]] ?? []
            return addons.compactMap { addon in
                guard let id = addon["id"] as? String, addon["type"] as? String == "extension",
                      let location = addon["location"] as? String, !location.hasPrefix("app-builtin"),
                      location != "app-system-defaults", !id.hasSuffix("@mozilla.org"), !id.hasSuffix("@mozilla.com")
                else { return nil }
                let outside = location != "app-profile" || addon["foreignInstall"] as? Bool == true
                return StartupEntry(kind: .browserExtension,
                                    name: (addon["defaultLocale"] as? [String: Any])?["name"] as? String ?? id,
                                    path: addon["path"] as? String ?? file, detail: browser,
                                    isOn: addon["active"] as? Bool ?? true, concerns: outside ? [.fromOutside] : [])
            }
        }
    }

    // MARK: Safari, whose add-ons come inside apps

    private static func safari(_ places: HealthPlaces) -> [StartupEntry] {
        let points = ["com.apple.Safari.web-extension", "com.apple.Safari.extension", "com.apple.Safari.content-blocker"]
        return AppTrust.apps(in: places.applications).flatMap { app -> [StartupEntry] in
            let folder = app + "/Contents/PlugIns"
            return StartupCheck.names(folder).filter { $0.hasSuffix(".appex") }.compactMap { name in
                let info = NSDictionary(contentsOfFile: "\(folder)/\(name)/Contents/Info.plist")
                guard let point = (info?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String,
                      points.contains(point) else { return nil }
                let title = (info?["CFBundleDisplayName"] ?? info?["CFBundleName"]) as? String
                    ?? (name as NSString).deletingPathExtension
                return StartupEntry(kind: .browserExtension, name: title, path: "\(folder)/\(name)", detail: "Safari")
            }
        }
    }

    // MARK: Rules set over a browser

    /// The rules that put things into a browser, or decide where it goes.
    private static let rules: [(key: String, title: String)] = [
        ("ExtensionInstallForcelist", "Add-ons it must have"),
        ("ExtensionSettings", "How add-ons are installed"),
        ("HomepageLocation", "Its home page"),
        ("NewTabPageLocation", "Its new tab page"),
        ("DefaultSearchProviderSearchURL", "Where it searches"),
        ("RestoreOnStartupURLs", "Pages it opens when it starts"),
        ("Extensions", "Add-ons it must have"),
        ("Homepage", "Its home page"),
        ("SearchEngines", "Where it searches"),
    ]

    private static func policies(_ browser: Browser, places: HealthPlaces) -> [StartupEntry] {
        let managed = places.library + "/Managed Preferences"
        var sources: [(path: String, values: [String: Any])] = ["\(managed)/\(browser.id).plist",
                                                               "\(managed)/\(places.user)/\(browser.id).plist"]
            .compactMap { path in
                (NSDictionary(contentsOfFile: path) as? [String: Any]).map { (path, $0) }
            }
        // Firefox also takes rules from a file put inside it.
        let file = browser.appPath + "/Contents/Resources/distribution/policies.json"
        if let values = json(file)?["policies"] as? [String: Any] { sources.append((file, values)) }
        return sources.flatMap { source in
            rules.compactMap { rule in
                guard let value = source.values[rule.key] else { return nil }
                return StartupEntry(kind: .browserPolicy, name: "\(browser.name): \(rule.title)", path: source.path,
                                    detail: String(describe(value).prefix(200)), concerns: [.fromOutside])
            }
        }
    }

    private static func describe(_ value: Any) -> String {
        switch value {
        case let list as [Any]: list.map(describe).joined(separator: ", ")
        case let map as [String: Any]: map.keys.sorted().joined(separator: ", ")
        default: "\(value)"
        }
    }

    private static func json(_ path: String) -> [String: Any]? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
