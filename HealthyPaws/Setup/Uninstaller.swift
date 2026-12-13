import AppKit
import os
import PawsWire

/// Help ▸ Uninstall HealthyPaws…: takes HealthyPaws Helper out of the login items and closes it, taking the paw out of
/// the menu bar, and, if the person asks, deletes HealthyPaws' settings, records and Dog House. Then the Finder shows
/// HealthyPaws for the person to move to the Trash. Deleting the app alone would leave the Helper's registration behind.
/// Nothing here is root's, so no password is asked for.
@MainActor
struct Uninstaller {
    let model: AppModel
    private let log = Logger(subsystem: PawsIdentifiers.app, category: "Setup")

    /// Set once the person chose to delete everything: the window saves a little as HealthyPaws quits, which goes again.
    static var erasing = false

    /// Asks first, with a choice to delete the settings, records and Dog House too.
    func confirm(in window: NSWindow?) {
        guard model.snapshot?.scan == nil, !model.updater.isInstalling else {
            model.problem = "HealthyPaws is busy with something else. Try again once it’s done."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Uninstall HealthyPaws?"
        alert.informativeText = "HealthyPaws closes HealthyPaws Helper and takes it out of your login items. Then the Finder shows HealthyPaws for you to move it to the Trash."
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Also delete HealthyPaws’ settings, records and Dog House"
        alert.suppressionButton?.state = .off
        alert.addButton(withTitle: "Uninstall")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let erasing = alert.suppressionButton?.state == .on
            Task {
                let problems = await run(erasing: erasing)
                finish(problems, erased: erasing, in: window)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }

    /// Removes it all, step by step, going on past what fails, and says what couldn't be removed.
    func run(erasing: Bool) async -> [String] {
        var problems: [String] = []
        model.letHelperGo()
        do {
            try await Task.detached { try HelperRegistration.unregisterAll() }.value
        } catch {
            problems.append("HealthyPaws Helper is still in your login items (\(error.localizedDescription)). Remove it in System Settings ▸ General ▸ Login Items & Extensions.")
        }
        // Taking the registration back closes the Helper. One opened some other way (a copy run from a build folder)
        // is closed here, so no paw is left in the menu bar.
        let closed = await Self.closeHelpers()
        if !closed {
            problems.append("HealthyPaws Helper couldn’t be closed. It closes when you log out.")
        }
        if erasing {
            Self.erasing = true
            problems += Self.erase()
        }
        log.info("Uninstalled, with \(problems.count) problems\(erasing ? ", data deleted" : "", privacy: .public)")
        return problems
    }

    /// Asks every HealthyPaws Helper still running to quit, then makes it, three seconds on. Whether none is left.
    private static func closeHelpers() async -> Bool {
        let running = { NSRunningApplication.runningApplications(withBundleIdentifier: PawsIdentifiers.helper).filter { !$0.isTerminated } }
        guard !running().isEmpty else { return true }
        running().forEach { $0.terminate() }
        for _ in 0 ..< 30 where !running().isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        running().forEach { $0.forceTerminate() }
        for _ in 0 ..< 10 where !running().isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
        return running().isEmpty
    }

    /// Deletes what HealthyPaws and its Helper keep in the home folder, and says what couldn't be deleted. The virus
    /// definitions stay in their shared folder, which only HealthyPaws' programs may change.
    @discardableResult
    static func erase() -> [String] {
        let library = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        var places = [library.appendingPathComponent("Application Support/HealthyPaws", isDirectory: true)]
        for id in [PawsIdentifiers.app, PawsIdentifiers.helper] {
            places.append(library.appendingPathComponent("Caches/\(id)"))
            places.append(library.appendingPathComponent("HTTPStorages/\(id)"))
            places.append(library.appendingPathComponent("Saved Application State/\(id).savedState"))
        }
        var problems: [String] = []
        for place in places where FileManager.default.fileExists(atPath: place.path) {
            do {
                try FileManager.default.removeItem(at: place)
            } catch {
                problems.append("\((place.path as NSString).abbreviatingWithTildeInPath) wasn’t deleted: \(error.localizedDescription)")
            }
        }
        for id in [PawsIdentifiers.app, PawsIdentifiers.helper] {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        return problems
    }

    /// Says how it went, then shows HealthyPaws in the Finder and quits.
    private func finish(_ problems: [String], erased: Bool, in window: NSWindow?) {
        let alert = NSAlert()
        var lines: [String] = []
        if problems.isEmpty {
            alert.messageText = "HealthyPaws is almost gone"
            lines.append("To finish, move HealthyPaws to the Trash. The Finder shows it when you click Show in Finder.")
        } else {
            alert.alertStyle = .warning
            alert.messageText = "Some of HealthyPaws couldn’t be removed"
            lines += problems
        }
        lines.append(erased ? "Its settings, records and Dog House are deleted."
            : "Its settings, records and Dog House are kept, in case you install HealthyPaws again.")
        alert.informativeText = lines.joined(separator: "\n\n")
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "Quit")
        let done: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
            NSApp.terminate(nil)
        }
        if let window, window.isVisible { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }
}
