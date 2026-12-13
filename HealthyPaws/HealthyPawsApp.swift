import AppKit
import HealthyPawsKit
import SwiftUI

@main
struct HealthyPawsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("HealthyPaws", id: "main") {
            RootView(model: delegate.model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1140, height: 780)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About HealthyPaws") { AboutWindowController.show() }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { delegate.model.perform(.checkForUpdates) }
            }
            CommandGroup(replacing: .appSettings) { SettingsMenuItem() }
            CommandMenu("Scan") {
                Button("Quick Scan") { delegate.model.scan(.quick) }
                    .keyboardShortcut("1", modifiers: [.command, .shift])
                Button("System Scan") { delegate.model.scan(.system) }
                    .keyboardShortcut("2", modifiers: [.command, .shift])
                Button("Deep Scan") { delegate.model.scan(.fullSystem) }
                    .keyboardShortcut("3", modifiers: [.command, .shift])
                Button("Scan Files…") { delegate.model.chooseFiles() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .help) {
                Button("Uninstall HealthyPaws…") {
                    Uninstaller(model: delegate.model).confirm(in: NSApp.keyWindow ?? NSApp.mainWindow)
                }
            }
        }

        Settings {
            SettingsView(model: delegate.model)
        }
        // Its menu item is the one above.
        .commandsRemoved()
    }
}

/// HealthyPaws ▸ Settings…, in place of the one the Settings scene brings, which macOS draws a gear beside.
private struct SettingsMenuItem: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") { openSettings() }
            .keyboardShortcut(",")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var opening: Opening?

    /// Before the files the app was opened with arrive: they're scanned by the Helper, which this sets up.
    func applicationWillFinishLaunching(_: Notification) {
        if HelperRegistration.refreshIfAsked() { exit(0) }
        #if DEBUG
        if HelperRegistration.unregisterIfAsked() { exit(0) }
        if Snapshots.isWanted { return }
        #endif
        // The splash screen and the update check come first; the window waits for them (see Opening).
        model.beginOpening()
        model.start()
    }

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.servicesProvider = self
        #if DEBUG
        Snapshots.run(model)
        if Snapshots.isWanted { return }
        #endif
        let opening = Opening(model: model)
        self.opening = opening
        opening.start()
    }

    /// The Dock icon brings the window forward, but not while HealthyPaws is still opening (or updating as it opens):
    /// the window comes once it has.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        model.hasOpened
    }

    func application(_: NSApplication, open urls: [URL]) {
        model.open(urls)
    }

    func applicationDidBecomeActive(_: Notification) {
        model.refresh()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }

    /// After Uninstall with everything deleted, what the window saved as it closed goes too.
    func applicationWillTerminate(_: Notification) {
        if Uninstaller.erasing { Uninstaller.erase() }
    }

    /// Never while macOS's installer is replacing the app.
    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        model.updater.isInstalling ? .terminateCancel : .terminateNow
    }

    /// "Scan with HealthyPaws", in Finder's Services menu.
    @objc func scanWithHealthyPaws(_ pasteboard: NSPasteboard, userData _: String?,
                                   error _: AutoreleasingUnsafeMutablePointer<NSString>) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        NSApp.activate()
        model.scanFiles(urls)
    }
}
