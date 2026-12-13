import Foundation
import HealthyPawsKit
import os
import PawsWire
import ServiceManagement

/// HealthyPaws Helper's launch agent, which is how macOS opens the Helper at login and whenever the window connects.
/// It's always registered: with "Start at login" off, the Helper opened at login just quits again.
///
/// macOS ties a registration to the code signature of the copy of HealthyPaws that made it, and can keep it when that
/// copy goes. After a copy signed another way (a build of one's own, then HealthyPaws' installer, or the other way round),
/// launchd then refuses to open the Helper, again and again, until the registration is made afresh: `refresh()` does that.
/// None of it needs the main thread, so the slower parts can be called away from it.
nonisolated enum HelperRegistration {
    enum State: Equatable {
        case enabled
        /// Switched off in System Settings ▸ General ▸ Login Items & Extensions.
        case needsApproval
        case failed(String)
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private static var service: SMAppService { .agent(plistName: HelperNames.launchAgent) }
    private static let log = Logger(subsystem: PawsIdentifiers.app, category: "Helper")

    /// Whether the Helper is registered, switched on or not.
    static var isRegistered: Bool { service.status == .enabled || service.status == .requiresApproval }

    static func register() -> State {
        if service.status == .enabled { return .enabled }
        do {
            try service.register()
        } catch {
            return service.status == .requiresApproval ? .needsApproval : .failed(error.localizedDescription)
        }
        return service.status == .requiresApproval ? .needsApproval : .enabled
    }

    /// Takes the registration back, which also closes the Helper: for Help ▸ Uninstall HealthyPaws…, and before making
    /// it afresh. Copies of HealthyPaws run from elsewhere (a build folder, Xcode's) may have left registrations of their
    /// own, which macOS reuses, so it's tried until none is left, three times at most.
    static func unregisterAll() throws {
        for _ in 0 ..< 3 {
            guard isRegistered else { return }
            try service.unregister()
            // launchd lets the Helper go a moment before macOS says it's no longer registered.
            for _ in 0 ..< 10 where isRegistered { Thread.sleep(forTimeInterval: 0.1) }
        }
        if isRegistered { throw Failure(errorDescription: "macOS still has HealthyPaws Helper registered.") }
    }

    /// Takes the registration back and makes it again from this copy, so launchd checks the Helper against this copy's
    /// signature. Takes a moment: call it away from the main thread while the window is open.
    static func refresh() -> State {
        do {
            try unregisterAll()
        } catch {
            // Registering again may still put things right.
            log.error("Taking HealthyPaws Helper’s registration back failed: \(error.localizedDescription, privacy: .public)")
        }
        let state = register()
        log.info("HealthyPaws Helper is registered afresh: \(String(describing: state), privacy: .public)")
        return state
    }

    /// `HealthyPaws -HPRefreshHelper YES` makes the registration afresh, then quits without opening a window. HealthyPaws'
    /// installer runs it for everyone logged in whose Helper is set up, so the new copy's Helper opens. Where the Helper
    /// isn't registered, it's left so: the app registers it when it's first opened.
    static func refreshIfAsked() -> Bool {
        guard UserDefaults.standard.bool(forKey: "HPRefreshHelper") else { return false }
        guard isRegistered else {
            print("HealthyPaws Helper isn’t registered, so it’s left as it is.")
            return true
        }
        switch refresh() {
        case .enabled: print("HealthyPaws Helper is registered afresh.")
        case .needsApproval: print("HealthyPaws Helper is registered afresh, and switched off in System Settings.")
        case let .failed(reason): print("Registering HealthyPaws Helper afresh failed: \(reason)")
        }
        return true
    }

    static func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }

    #if DEBUG
    /// `HealthyPaws -HPUnregister YES` takes the registration back and quits: a copy run from Xcode registers its Helper
    /// from the build folder.
    static func unregisterIfAsked() -> Bool {
        guard UserDefaults.standard.bool(forKey: "HPUnregister") else { return false }
        do {
            try service.unregister()
            print("HealthyPaws Helper is no longer registered.")
        } catch {
            print("Unregistering failed: \(error.localizedDescription)")
        }
        return true
    }
    #endif
}
