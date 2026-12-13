import AppKit
import HealthyPawsKit
import os
import PawsWire

@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    private var core: HelperCore!
    private var server: HelperServer!
    private var link: LinkServer!
    private var menuBar: MenuBar!
    private var updates: HelperUpdates!
    private var notices: Notices!
    private var leaving: Task<Void, Never>?
    private var removalWatch: AppRemovalWatch?
    private let log = Logger(subsystem: PawsIdentifiers.helper, category: "Helper")

    /// HealthyPaws' app, which the Helper is inside.
    static var app: URL {
        (0 ..< 4).reduce(Bundle.main.bundleURL) { url, _ in url.deletingLastPathComponent() }
    }

    /// Opens the app at one of its pages.
    static func open(_ page: String) {
        guard let url = URL(string: "\(HelperNames.urlScheme)://\(page)") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HealthyPaws", isDirectory: true)
    }

    func applicationDidFinishLaunching(_: Notification) {
        #if DEBUG
        // Pictures of the panel, before anything of HealthyPaws' own is opened or started.
        if PanelSnapshots.run() { return }
        if HelperSelfTest.run() { return }
        #endif
        watchForRemoval()
        do {
            core = try HelperCore(folder: Self.supportFolder)
        } catch {
            log.fault("HealthyPaws couldn’t open its records: \(error.localizedDescription, privacy: .public)")
            // Leaving as though all were well: launchd would only open it into the same trouble again.
            exit(0)
        }
        server = HelperServer(core: core)
        link = LinkServer(core: core)
        menuBar = MenuBar(core: core)
        updates = HelperUpdates()
        updates.onChange = { [weak self] in self?.core.updateAvailable = self?.updates.available }
        updates.onInstall = { Self.open("update") }
        core.checkForAppUpdates = { [weak self] in self?.updates.checkNow() }
        core.onDefinitionsChecked = { [weak self] in self?.updates.look() }
        menuBar.onCheckForUpdates = { [weak self] in self?.updates.checkNow() }
        core.onChange = { [weak self] in self?.changed() }
        notices = Notices(core: core)
        core.onNotice = { [weak self] in self?.notices.tell($0) }
        server.onClientsChanged = { [weak self] in self?.changed() }
        // The Helper runs all day, so it looks again each time HealthyPaws is opened: GuardDog or PMail installed since
        // is asked about without anything being reinstalled.
        server.onWindowOpened = { [weak self] in self?.core.lookForPartners() }
        link.onClientsChanged = { [weak self] in self?.changed() }
        server.start()
        link.start()
        core.start()
        updates.start()
        // As the Helper starts for the person too, though not at a login they turned it off for.
        if core.settings.startAtLogin { core.lookForPartners() }
        if !core.settings.startAtLogin { leaveIfNobodyNeedsIt(after: 5) }
        changed()
    }

    /// Quits once HealthyPaws is moved to the Trash or deleted, taking the paw out of the menu bar: dragging HealthyPaws to
    /// the Trash uninstalls it, Helper and all. Quitting this way counts as all being well, so launchd doesn't open the
    /// Helper again, and the Engine and Scanner go with it. Only a Helper inside HealthyPaws watches: one run from a build
    /// folder on its own has no app to go with.
    private func watchForRemoval() {
        let app = AppRemovalWatch.enclosingApp()
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == PawsIdentifiers.app else { return }
        removalWatch = AppRemovalWatch(app: app, bundleIdentifier: PawsIdentifiers.app) { [weak self] in
            self?.log.info("HealthyPaws is gone: the Helper quits")
            self?.core?.save()
            NSApp.terminate(nil)
        }
        removalWatch?.start()
    }

    private func changed() {
        server.push()
        // With "Start at login" off, the paw shows only while HealthyPaws is being used.
        let inUse = core.settings.startAtLogin || server.clientCount > 0 || core.isScanning
        menuBar.refresh(visible: core.settings.showsMenuBarIcon && inUse)
        if core.settings.startAtLogin || isNeeded {
            leaving?.cancel()
            leaving = nil
        } else if leaving == nil {
            leaveIfNobodyNeedsIt(after: 30)
        }
    }

    /// The window is open, a scan is on, or another app is asking something.
    private var isNeeded: Bool {
        server.clientCount > 0 || core.isScanning || link.clientCount > 0 || core.linkChecks > 0 || !core.asking.isEmpty
    }

    /// Quits when "Start at login" is off and nothing is going on. launchd opens it again when the window, GuardDog or
    /// PMail connects.
    private func leaveIfNobodyNeedsIt(after seconds: Double) {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !core.settings.startAtLogin, !isNeeded else { return }
            NSApp.terminate(nil)
        }
    }
}
