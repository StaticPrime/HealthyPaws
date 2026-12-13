#if DEBUG
import AppKit
import HealthyPawsKit
import PawsWire
import PuggleLink
import SwiftUI

/// `HealthyPaws -HPSnapshots <folder>` draws the window's pages with made-up records to PNGs in the folder, light and
/// dark, then quits. It asks nothing of HealthyPaws Helper and changes nothing on the Mac. `-HPShots home-healthy,history`
/// draws only those, and `-HPLight YES` only the light ones. Each window comes to the front while its picture is taken,
/// so open the app with `open -W -n HealthyPaws.app --args …` for it to be the active one.
@MainActor
enum Snapshots {
    private static var folderPath: String? { UserDefaults.standard.string(forKey: "HPSnapshots") }
    static var isWanted: Bool { folderPath != nil }

    static func run(_ model: AppModel) {
        guard let path = folderPath else { return }
        Task {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSApp.windows.forEach { $0.orderOut(nil) }
            let wanted = UserDefaults.standard.string(forKey: "HPShots")?.split(separator: ",").map(String.init)
            let appearances = [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")]
            for (appearance, suffix) in appearances.prefix(UserDefaults.standard.bool(forKey: "HPLight") ? 1 : 2) {
                NSApp.appearance = NSAppearance(named: appearance)
                for shot in shots where wanted?.contains(shot.name) != false {
                    let model = AppModel()
                    // A linked shot is a Mac whose GuardDog can be asked, with TidyPaws on it too.
                    var sample = shot.snapshot
                    if shot.linked { sample.workingWith = [.guardDog, .pMail, .tidyPaws] }
                    model.show(sample: sample, dogHouse: dogHouse, history: history, macHealth: macHealth,
                               integrations: IntegrationsStatus(guardDogInstalled: true, guardDogLinked: shot.linked,
                                                                pMailInstalled: true, pMailLinked: shot.linked,
                                                                guardDogAsked: shot.linked ? Date() - 7200 : nil,
                                                                tidyPawsInstalled: shot.linked,
                                                                tidyPawsAsked: shot.linked ? Date() - 600 : nil),
                               network: shot.linked ? network : nil)
                    model.healthPart = shot.part
                    model.page = shot.page
                    model.settingsTab = shot.tab ?? .general
                    model.gather(shot.targets)
                    if let stage = shot.splashUpdate { model.updater.showSample(stage) }
                    let view: AnyView = if shot.about {
                        AnyView(AboutView())
                    } else if shot.splash {
                        AnyView(SplashView(updater: model.updater))
                    } else if let profile = shot.editing {
                        AnyView(ScanEditor(model: model, draft: ScanDraft(subject: .profile, profile: profile)))
                    } else if shot.sheet {
                        AnyView(FullDiskAccessView(model: model))
                    } else if shot.tab != nil {
                        AnyView(SettingsView(model: model))
                    } else {
                        AnyView(RootView(model: model))
                    }
                    let plain = shot.about || shot.splash || shot.editing != nil || shot.sheet || shot.tab != nil
                    await draw(view, size: shot.size, plain: plain, to: folder.appendingPathComponent("\(shot.name)\(suffix).png"))
                }
            }
            NSApp.terminate(nil)
        }
    }

    private struct Shot {
        var name: String
        var snapshot: HelperSnapshot
        var page = AppModel.Page.home
        var tab: AppModel.SettingsTab?
        var sheet = false
        var about = false
        /// The splash screen, and the update under way as HealthyPaws opens that it shows, if any.
        var splash = false
        var splashUpdate: AppUpdater.Stage?
        var targets: [URL] = []
        var part = AppModel.HealthPart.startup
        var editing: ScanProfile?
        var linked = false
        var size = NSSize(width: 980, height: 780)
    }

    private static func draw(_ view: AnyView, size: NSSize, plain: Bool, to file: URL) async {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        if !plain { style.insert(.fullSizeContentView) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if !plain {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        window.contentViewController = NSHostingController(rootView: view)
        window.setContentSize(size)
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(900))
        try? picture(of: window)?.representation(using: .png, properties: [:])?.write(to: file)
        window.close()
    }

    /// The window as the window server draws it (through `CGWindowListCreateImage`, looked up at run time: it's
    /// deprecated, but a debug build may still use it), else drawn by its views, which loses the sidebar's selection.
    private static func picture(of window: NSWindow) -> NSBitmapImageRep? {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: Create.self)
            // Just this window (kCGWindowListOptionIncludingWindow), unframed, at full resolution.
            if let image = create(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() {
                return NSBitmapImageRep(cgImage: image)
            }
        }
        guard let frame = window.contentView?.superview,
              let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
        frame.cacheDisplay(in: frame.bounds, to: image)
        return image
    }

    private static var shots: [Shot] {
        let now = Date()
        var ready = HelperSnapshot(version: AppModel.version, hasFullDiskAccess: true)
        ready.definitions = DefinitionsStatus(versions: DefinitionVersions(daily: 28207, main: 63, bytecode: 339, built: now - 40000),
                                              counts: ["mac": 36781, "windows": 3_329_945, "documents": 187_250, "linux": 38601,
                                                       "web": 15868, "mobile": 14338, "email": 2261, "media": 850, "other": 2228],
                                              appleVersion: "5377", appleRules: 591, lastChecked: now - 3000, lastUpdated: now - 40000)
        ready.definitions.lastSucceeded = now - 3000
        ready.lastSystemScan = now - 4000
        ready.lastFullScan = now - 3 * 86400
        ready.dogHouseCount = 3
        let health = macHealth
        ready.macHealth = HealthSummary(checkedAt: health.checkedAt, warnings: health.count(.warning),
                                        notices: health.count(.notice), appsCheckedAt: now)
        let home = NSHomeDirectory()
        ready.protection = ProtectionStatus(
            isOn: true,
            places: [("Downloads", WatchGroup.downloads), ("Desktop", .downloads), ("Documents", .downloads),
                     ("Library/Caches/Google", .browsers), ("Library/LaunchAgents", .startup), ("Library/Caches", .hiding),
                     ("Applications", .applications)].map { WatchedPlace(path: home + "/" + $0.0, group: $0.1) },
            browsers: [Browser(id: "com.apple.Safari", name: "Safari",
                               appPath: "/System/Cryptexes/App/System/Applications/Safari.app", folders: ["x"])],
            lastChecked: home + "/Downloads/Report.pkg", lastCheckedAt: now - 240)
        var due = ready
        due.lastSystemScan = nil
        due.lastFullScan = nil
        var updating = due
        updating.definitions.isUpdating = true
        var newVersion = ready
        newVersion.updateAvailable = "1.1"
        var scanning = ready
        var progress = ScanProgress(id: UUID(), kind: .system, deep: false,
                                    steps: [.definitions, .startupItems, .runningPrograms, .applications, .browsers, .files], startedAt: now)
        progress.step = .applications
        progress.current = NSHomeDirectory() + "/Applications/Sketching Tool.app/Contents/Frameworks/Canvas.framework/Versions/A/Canvas"
        progress.checked = 18_412
        progress.unchanged = 6_031
        progress.elapsed = 142
        progress.fraction = 0.37
        progress.secondsLeft = 260
        scanning.scan = progress
        var found = ready
        let scan = UUID()
        found.openFindings = [
            Finding(scanID: scan, path: NSHomeDirectory() + "/Downloads/Installer.pkg", name: "Osx.Trojan.Amos-10012345-0",
                    source: .definitions, date: now, size: 4_300_000, downloadedBy: "Safari",
                    downloadedFrom: "https://free-tools.example.com/get"),
            Finding(scanID: scan, path: NSHomeDirectory() + "/Applications/Free Player.app/Contents/MacOS/Free Player",
                    name: "Adware: Pirrit", source: .appleRules, date: now, size: 220_000,
                    appPath: NSHomeDirectory() + "/Applications/Free Player.app"),
        ]
        found.result = ScanRecord(id: scan, kind: .system, deep: false, startedAt: now - 372, finishedAt: now, outcome: .completed,
                                  checked: 48_211, unchanged: 31_882, tooLarge: 2, unreadable: 5, threats: 2)
        func elsewhere(_ file: String, _ name: String, _ system: OtherSystem) -> Finding {
            var finding = Finding(scanID: scan, path: NSHomeDirectory() + "/Downloads/" + file, name: name,
                                  source: .definitions, date: now, size: 640_000)
            finding.system = system
            return finding
        }
        let others = [elsewhere("setup.exe", "Win.Trojan.Agent-9981234-0", .windows),
                      elsewhere("wallpapers.apk", "Andr.Spyware.Agent-7712004-0", .android),
                      elsewhere("helper", "Unix.Malware.Miner-6650123-0", .linux)]
        var mixed = found
        mixed.openFindings += others
        mixed.result?.otherSystems = others.count
        var onlyOthers = ready
        onlyOthers.openFindings = others
        var clear = ready
        clear.result = ScanRecord(id: scan, kind: .files, deep: true, startedAt: now - 8, finishedAt: now, outcome: .completed,
                                  checked: 214, threats: 0)
        var new = HelperSnapshot(version: AppModel.version, hasFullDiskAccess: false)
        new.definitions.isUpdating = true
        var all: [Shot] = []
        all.append(Shot(name: "home-healthy", snapshot: ready, size: NSSize(width: 1100, height: 730)))
        all.append(Shot(name: "home-due", snapshot: due))
        all.append(Shot(name: "home-updating", snapshot: updating))
        all.append(Shot(name: "home-app-update", snapshot: newVersion))
        all.append(Shot(name: "home-first-run", snapshot: new))
        all.append(Shot(name: "scan-running", snapshot: scanning, page: .scan, size: NSSize(width: 980, height: 640)))
        all.append(Shot(name: "scan-found", snapshot: found, page: .scan))
        all.append(Shot(name: "scan-found-other-systems", snapshot: mixed, page: .scan, size: NSSize(width: 980, height: 940)))
        all.append(Shot(name: "home-other-systems", snapshot: onlyOthers, size: NSSize(width: 980, height: 760)))
        var finding = scanning
        finding.openFindings = found.openFindings
        finding.scan?.threats = 2
        all.append(Shot(name: "scan-running-found", snapshot: finding, page: .scan))
        var paused = scanning
        paused.scan?.pause = .lowPowerMode
        all.append(Shot(name: "scan-paused", snapshot: paused, page: .scan, size: NSSize(width: 980, height: 640)))
        all.append(Shot(name: "scan-other-systems", snapshot: onlyOthers, page: .scan, size: NSSize(width: 980, height: 720)))
        all.append(Shot(name: "scan-clear", snapshot: clear, page: .scan))
        all.append(Shot(name: "scan-choose", snapshot: ready, page: .scan))
        let gathered = ["/Downloads", "/Downloads/Installer.pkg", "/Documents/Invoice.docm"]
            .map { URL(fileURLWithPath: NSHomeDirectory() + $0) }
        all.append(Shot(name: "scan-files", snapshot: ready, page: .scan, targets: gathered))
        all.append(Shot(name: "definitions", snapshot: ready, page: .definitions, size: NSSize(width: 980, height: 840)))
        var extra = ready
        extra.settings.usesCommunityRules = true
        extra.definitions.communityRules = 12_564
        extra.definitions.communityUpdated = now - 40000
        extra.definitions.communityCounts = ["mac": 640, "windows": 9100, "documents": 310, "linux": 1150, "web": 380,
                                             "mobile": 900, "email": 24, "other": 60]
        all.append(Shot(name: "definitions-community", snapshot: extra, page: .definitions,
                        size: NSSize(width: 980, height: 840)))
        var planned = ready
        planned.settings.systemTypes = [.windows, .documents]
        planned.settings.profiles = [
            ScanProfile(name: "Downloads and Desktop", paths: [home + "/Downloads", home + "/Desktop"], types: [.windows],
                        timing: ScanTiming(every: .day, hour: 18)),
            ScanProfile(name: "Mail attachments", paths: [home + "/Library/Mail"], types: [.documents, .email]),
        ]
        all.append(Shot(name: "scan-profiles", snapshot: planned, page: .scan))
        all.append(Shot(name: "profiles", snapshot: planned, page: .profiles, size: NSSize(width: 980, height: 680)))
        all.append(Shot(name: "profile-editor", snapshot: planned, editing: planned.settings.profiles[0],
                        size: NSSize(width: 540, height: 620)))
        all.append(Shot(name: "statistics", snapshot: planned, page: .statistics, size: NSSize(width: 980, height: 735)))
        all.append(Shot(name: "mac-health", snapshot: ready, page: .macHealth, size: NSSize(width: 980, height: 620)))
        all.append(Shot(name: "mac-health-apps", snapshot: ready, page: .macHealth, part: .apps))
        all.append(Shot(name: "mac-health-privacy", snapshot: ready, page: .macHealth, part: .privacy))
        all.append(Shot(name: "dog-house", snapshot: ready, page: .dogHouse, size: NSSize(width: 980, height: 500)))
        all.append(Shot(name: "history", snapshot: ready, page: .history))
        all.append(Shot(name: "full-disk-access", snapshot: new, sheet: true, size: NSSize(width: 560, height: 360)))
        all.append(Shot(name: "settings-general", snapshot: ready, tab: .general, size: NSSize(width: 560, height: 520)))
        all.append(Shot(name: "settings-protection", snapshot: ready, tab: .protection, size: NSSize(width: 560, height: 520)))
        all.append(Shot(name: "settings-notifications", snapshot: ready, tab: .notifications, size: NSSize(width: 560, height: 520)))
        all.append(Shot(name: "settings-integrations", snapshot: ready, tab: .integrations, size: NSSize(width: 560, height: 520)))
        all.append(Shot(name: "settings-integrations-linked", snapshot: ready, tab: .integrations, linked: true,
                        size: NSSize(width: 560, height: 520)))
        // GuardDog's cut-off is offered only for a program that's there: to see it, open with CFFIXED_USER_HOME set to a
        // folder that holds a stand-in Applications/Free Player.app.
        var reported = found
        var program = Finding(scanID: scan, path: home + "/Applications/Free Player.app/Contents/MacOS/Free Player",
                              name: "Osx.Trojan.Amos-10012345-0", source: .definitions, date: now,
                              appPath: home + "/Applications/Free Player.app")
        program.evidence = ["GuardDog saw it try to reach bad.example.com, which is on a blocklist."]
        reported.openFindings = [program]
        all.append(Shot(name: "definitions-linked", snapshot: ready, page: .definitions, linked: true))
        all.append(Shot(name: "scan-reported", snapshot: reported, page: .scan, linked: true,
                        size: NSSize(width: 980, height: 660)))
        all.append(Shot(name: "about", snapshot: ready, about: true, size: NSSize(width: 360, height: 460)))
        all.append(Shot(name: "splash", snapshot: ready, splash: true, size: SplashWindowController.size))
        all.append(Shot(name: "splash-updating", snapshot: ready, splash: true,
                        splashUpdate: .downloading(version: "1.2.0", received: 61_200_000, size: 148_500_000),
                        size: SplashWindowController.size))
        return all
    }

    private static var network: NetworkSummary {
        let now = Date()
        return NetworkSummary(firstSeen: now - 2 * 86400, destinations: [
            NetworkSummary.Destination(host: "bad.example.com", lastSeen: now - 600, connections: 12, isBlocklisted: true),
            NetworkSummary.Destination(host: "updates.example.com", lastSeen: now - 3600),
        ])
    }

    private static var macHealth: HealthReport {
        let home = NSHomeDirectory()
        let known = CodeSignature(.developerID, team: "AB12CD34EF", developer: "Meadow Software", notarised: true)
        let unsigned = CodeSignature(.unsigned)
        let hidden = home + "/Library/Application Support/.updates/agent"
        let player = "/Applications/Free Player.app"
        var report = HealthReport(checkedAt: Date() - 4000, unlisted: [.camera, .microphone])
        report.appsCheckedAt = report.checkedAt
        report.startup = [
            StartupEntry(kind: .launchAgent, name: "com.example.updates",
                         path: home + "/Library/LaunchAgents/com.example.updates.plist", program: hidden,
                         signature: unsigned, concerns: [.unsigned, .oddPlace]),
            StartupEntry(kind: .browserExtension, name: "Search Helper", path: home + "/Library/Extensions/search",
                         detail: "Chrome", concerns: [.fromOutside]),
            StartupEntry(kind: .launchDaemon, name: "com.meadow.backup.helper",
                         path: "/Library/LaunchDaemons/com.meadow.backup.helper.plist",
                         program: "/Library/PrivilegedHelperTools/com.meadow.backup.helper", signature: known),
            StartupEntry(kind: .shellProfile, name: ".zshrc", path: home + "/.zshrc"),
        ]
        report.apps = [
            AppRecord(name: "Free Player", path: player, version: "2.4", signature: unsigned,
                      concerns: [.unsigned, .openedAnyway]),
            AppRecord(name: "Meadow Backup", path: "/Applications/Meadow Backup.app", version: "5.1", signature: known),
            AppRecord(name: "Old Utility", path: "/Applications/Old Utility.app", version: "1.0",
                      signature: CodeSignature(.developerID, developer: "A. Developer"), concerns: [.notNotarised]),
        ]
        report.privacy = [
            PrivacyGrant(access: .screen, client: "com.example.player", name: "Free Player", path: player,
                         signature: unsigned, concerns: [.unsigned, .unverifiedWatcher]),
            PrivacyGrant(access: .screen, client: "com.meadow.meet", name: "Meeting Room",
                         path: "/Applications/Meeting Room.app", signature: known),
            PrivacyGrant(access: .control, client: "com.meadow.tidy", name: "Window Tidier",
                         path: "/Applications/Window Tidier.app", signature: known),
            // Left over from an app that's been removed.
            PrivacyGrant(access: .screen, client: "com.example.recorder", name: "com.example.recorder",
                         concerns: [.notInstalled]),
        ]
        return report
    }

    private static var dogHouse: [DogHouseItem] {
        let home = NSHomeDirectory()
        let day: TimeInterval = 86400
        func item(_ path: String, _ name: String, _ source: DetectionSource, days: Double, size: Int64,
                  folder: Bool = false) -> DogHouseItem {
            DogHouseItem(id: UUID(), originalPath: path, name: name, source: source, date: Date() - days * day,
                         size: size, isFolder: folder, needsAdministrator: false)
        }
        let installer = item(home + "/Downloads/Video Update.dmg", "Osx.Adware.Pirrit-77", .definitions, days: 1, size: 2_100_000)
        let app = item("/Applications/Free Player.app", "Adware: Pirrit", .appleRules, days: 3, size: 48_000_000, folder: true)
        let agent = item(home + "/Library/LaunchAgents/com.example.helper.plist", "Osx.Trojan.Amos-10012345-0",
                         .definitions, days: 20, size: 900)
        return [installer, app, agent]
    }

    private static var history: HistoryPage {
        let now = Date()
        var scans: [ScanRecord] = []
        for day in 0 ..< 6 {
            let kind: ScanKind = day == 3 ? .fullSystem : .system
            let started: Date = now - Double(day) * 86400
            var scan = ScanRecord(id: UUID(), kind: kind, deep: day == 3, startedAt: started, finishedAt: started + 380,
                                  outcome: day == 4 ? .stopped : .completed)
            scan.checked = 48_000 - day * 311
            scan.threats = day == 1 ? 1 : 0
            scans.append(scan)
        }
        var found = Finding(scanID: UUID(), path: NSHomeDirectory() + "/Downloads/Update.pkg",
                            name: "Osx.Trojan.Amos-10012345-0", source: .definitions, state: .quarantined, date: now)
        found.automatic = true
        return HistoryPage(scans: scans, findings: [found])
    }
}
#endif
