#if DEBUG
import AppKit
import HealthyPawsKit
import PawsWire
import SwiftUI

/// `HealthyPaws Helper -HPPanelSnapshots <folder>` draws the menu bar panel in made-up states to PNGs in the folder,
/// with a tile's details beside it where a shot opens one, then quits. The panel is dark whatever the Mac's look, so
/// each is drawn once. It's checked before anything else starts: it opens no records, starts no scan, asks nothing of
/// HealthyPaws' window and changes nothing. `-HPShots healthy,threat` draws only those.
@MainActor
enum PanelSnapshots {
    static func run() -> Bool {
        guard let path = UserDefaults.standard.string(forKey: "HPPanelSnapshots") else { return false }
        Task {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let wanted = UserDefaults.standard.string(forKey: "HPShots")?.split(separator: ",").map(String.init)
            for shot in shots where wanted?.contains(shot.name) != false {
                await draw(shot, to: folder.appendingPathComponent("panel-\(shot.name).png"))
            }
            print("Panel snapshots: \(folder.path)")
            exit(0)
        }
        return true
    }

    private struct Shot {
        var name: String
        var state: PanelState
        /// The tile whose details show beside the panel.
        var detail: PanelTile?
        /// As tall as it needs, rather than scrolling as it would on a screen.
        var tall = true
    }

    private static func draw(_ shot: Shot, to file: URL) async {
        let model = PanelModel()
        model.show(sample: shot.state)
        model.scrollHeight = shot.tall ? 3000 : min(600, PanelWindow.room(on: NSScreen.main) - 130)
        let panel = PanelWindow(content: { PanelHostingController.make(HelperPanel(model: model)) },
                                side: { PanelHostingController.make(PanelDetailView(model: model)) })
        model.onDetail = { tile in if tile == nil { panel.closeSide() } else { panel.showSide() } }
        panel.show(under: nil)
        model.detail = shot.detail
        try? await Task.sleep(for: .milliseconds(1400))
        if let window = panel.window, let main = picture(of: window) {
            var image = main
            if shot.detail != nil, let side = panel.side, let beside = picture(of: side),
               let both = Self.side(by: beside, main) {
                image = both
            }
            try? image.representation(using: .png, properties: [:])?.write(to: file)
            print("  \(file.lastPathComponent): \(image.pixelsWide / 2) × \(image.pixelsHigh / 2) points")
        }
        panel.close()
    }

    /// The details and the panel side by side, tops level, as they're seen.
    private static func side(by left: NSBitmapImageRep, _ right: NSBitmapImageRep) -> NSBitmapImageRep? {
        let gap = Int(PanelWindow.sideGap * 2)
        let width = left.pixelsWide + gap + right.pixelsWide
        let height = max(left.pixelsHigh, right.pixelsHigh)
        guard let both = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: both) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        left.draw(in: NSRect(x: 0, y: height - left.pixelsHigh, width: left.pixelsWide, height: left.pixelsHigh))
        right.draw(in: NSRect(x: left.pixelsWide + gap, y: height - right.pixelsHigh, width: right.pixelsWide,
                              height: right.pixelsHigh))
        NSGraphicsContext.restoreGraphicsState()
        return both
    }

    /// The window as the window server draws it (`CGWindowListCreateImage`, looked up at run time, as the window's own
    /// snapshots do), else drawn by its views.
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

    // MARK: Made-up states

    private static var shots: [Shot] {
        let now = Date()
        let day: TimeInterval = 86400
        let home = NSHomeDirectory()

        // All's well: scanned an hour ago, everything up to date, automatic protection on.
        var settings = PawsSettings()
        settings.profiles = [ScanProfile(name: "Photos Library", target: .chosen, paths: [home + "/Pictures"],
                                         timing: ScanTiming(isOn: true, every: .week, hour: 20, weekday: 6))]
        var ready = HelperSnapshot(version: "1.0.3", hasFullDiskAccess: true, settings: settings)
        ready.definitions = DefinitionsStatus(versions: DefinitionVersions(daily: 28207, main: 63, bytecode: 339, built: now - 40000),
                                              counts: ["mac": 36781, "windows": 3_329_945, "documents": 187_250, "linux": 38601,
                                                       "web": 15868, "mobile": 14338, "email": 2261, "media": 850, "other": 2228],
                                              appleVersion: "5377", appleRules: 591, lastChecked: now - 3000,
                                              lastUpdated: now - 40000)
        ready.definitions.lastSucceeded = now - 3000
        ready.lastQuickScan = now - 4000
        ready.lastSystemScan = now - 2 * day
        ready.lastFullScan = now - 9 * day
        ready.dogHouseCount = 3
        ready.macHealth = HealthSummary(checkedAt: now - 5 * 3600, warnings: 0, notices: 4, appsCheckedAt: now - day)
        ready.protection = ProtectionStatus(
            isOn: true,
            places: [("Downloads", WatchGroup.downloads), ("Desktop", .downloads), ("Documents", .downloads),
                     ("Library/Caches/Google", .browsers), ("Library/Safari", .browsers), ("Library/LaunchAgents", .startup),
                     ("Library/Caches", .hiding), ("Applications", .applications)]
                .map { WatchedPlace(path: home + "/" + $0.0, group: $0.1) },
            browsers: [Browser(id: "com.apple.Safari", name: "Safari", appPath: "/Applications/Safari.app"),
                       Browser(id: "com.google.Chrome", name: "Google Chrome", appPath: "/Applications/Google Chrome.app")],
            lastChecked: home + "/Downloads/Report.pkg", lastCheckedAt: now - 240)
        let quick = ScanRecord(id: UUID(), kind: .quick, deep: false, startedAt: now - 4100, finishedAt: now - 4000,
                               outcome: .completed, checked: 4_212, unchanged: 3_870)
        let dogHouse = dogHouseItems(now: now)
        let healthy = PanelState(snapshot: ready, latestScan: quick, healthGroups: .init(), newestInDogHouse: dogHouse,
                                 now: now)

        // A System Scan that found two threats, and a file for another system.
        var found = ready
        let scan = UUID()
        found.openFindings = [
            Finding(scanID: scan, path: home + "/Downloads/Installer.pkg", name: "Osx.Trojan.Amos-10012345-0",
                    source: .definitions, date: now, size: 4_300_000),
            Finding(scanID: scan, path: home + "/Applications/Free Player.app/Contents/MacOS/Free Player",
                    name: "Adware: Pirrit", source: .appleRules, date: now, size: 220_000,
                    appPath: home + "/Applications/Free Player.app"),
        ]
        var other = Finding(scanID: scan, path: home + "/Downloads/setup.exe", name: "Win.Trojan.Agent-9981234-0",
                            source: .definitions, date: now, size: 640_000)
        other.system = .windows
        found.openFindings.append(other)
        let system = ScanRecord(id: scan, kind: .system, deep: false, startedAt: now - 372, finishedAt: now - 60,
                                outcome: .completed, checked: 48_211, unchanged: 31_882, threats: 2)
        found.result = system
        found.lastSystemScan = now - 60
        var threat = healthy
        threat.snapshot = found
        threat.latestScan = system

        // A System Scan a third of the way through.
        var scanning = healthy
        var progress = ScanProgress(id: UUID(), kind: .system, deep: false,
                                    steps: [.definitions, .startupItems, .runningPrograms, .applications, .browsers, .files],
                                    startedAt: now - 142)
        progress.step = .applications
        progress.current = home + "/Applications/Sketching Tool.app/Contents/Frameworks/Canvas.framework/Versions/A/Canvas"
        progress.checked = 18_412
        progress.unchanged = 6_031
        progress.elapsed = 142
        progress.fraction = 0.37
        scanning.snapshot.scan = progress

        // No Quick Scan ever, and the System Scan and Deep Scan late: all three due, so Latest Scan offers two.
        var due = healthy
        due.snapshot.lastQuickScan = nil
        due.snapshot.lastSystemScan = now - 15 * day
        due.snapshot.lastFullScan = now - 40 * day
        due.dueScans = [.system, .fullSystem]
        due.latestScan = ScanRecord(id: UUID(), kind: .fullSystem, deep: true, startedAt: now - 20 * day - 3000,
                                    finishedAt: now - 20 * day, outcome: .completed, checked: 512_004, unchanged: 0)
        due.snapshot.urgency = .overdue

        // A Quick Scan today, with the System Scan and Deep Scan due; and the Deep Scan alone due.
        var longer = healthy
        longer.dueScans = [.system, .fullSystem]
        var deep = healthy
        deep.dueScans = [.fullSystem]

        // Mac Health has things to look at, and a new HealthyPaws is out.
        var attention = healthy
        attention.snapshot.updateAvailable = "1.1"
        attention.snapshot.macHealth = HealthSummary(checkedAt: now - 2 * 3600, warnings: 3, notices: 6, appsCheckedAt: now - day)
        attention.healthGroups = .init(startup: 2, apps: 0, privacy: 1)

        // Mac Health alone has things to look at.
        var warnings = attention
        warnings.snapshot.updateAvailable = nil

        // The scan, paused while the Mac is on Low Power Mode.
        var paused = scanning
        paused.snapshot.scan?.pause = .lowPowerMode

        // Definitions that couldn't update.
        var old = healthy
        old.snapshot.definitions.error = "HealthyPaws couldn’t reach the definitions’ server. It tries again in a few hours."
        old.snapshot.definitions.lastSucceeded = now - 4 * day
        old.snapshot.definitions.lastChecked = now - 3600
        old.snapshot.definitions.lastUpdated = now - 4 * day

        // Automatic protection turned off, and no Full Disk Access.
        var off = old
        off.snapshot.hasFullDiskAccess = false
        off.snapshot.settings.protectsAutomatically = false
        off.snapshot.protection = ProtectionStatus(isOn: false)

        return [
            Shot(name: "healthy", state: healthy),
            Shot(name: "threat", state: threat),
            Shot(name: "scanning", state: scanning),
            Shot(name: "due", state: due),
            Shot(name: "attention", state: attention),
            Shot(name: "latest-scan", state: due, detail: .latestScan),
            Shot(name: "latest-scan-longer", state: longer, detail: .latestScan),
            Shot(name: "latest-scan-deep", state: deep, detail: .latestScan),
            Shot(name: "latest-scan-none", state: healthy, detail: .latestScan),
            Shot(name: "mac-health", state: warnings, detail: .macHealth),
            Shot(name: "dog-house", state: healthy, detail: .dogHouse),
            Shot(name: "off", state: off),
            Shot(name: "definitions-old", state: old),
            Shot(name: "paused", state: paused),
            Shot(name: "screen", state: threat, tall: false),
        ]
    }

    private static func dogHouseItems(now: Date) -> [DogHouseItem] {
        let home = NSHomeDirectory()
        let day: TimeInterval = 86400
        func item(_ path: String, _ name: String, days: Double) -> DogHouseItem {
            DogHouseItem(id: UUID(), originalPath: path, name: name, source: .definitions, date: now - days * day,
                         size: 1_000_000, isFolder: false, needsAdministrator: false)
        }
        return [item(home + "/Downloads/Video Update.dmg", "Osx.Adware.Pirrit-77", days: 1),
                item("/Applications/Free Player.app", "Adware: Pirrit", days: 3),
                item(home + "/Library/LaunchAgents/com.example.helper.plist", "Osx.Trojan.Amos-10012345-0", days: 20)]
    }
}
#endif
