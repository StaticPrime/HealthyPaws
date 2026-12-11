import AppKit
import HealthyPawsKit
import SwiftUI

/// The paw in the menu bar. A click opens the panel; a right-click, the menu.
@MainActor
final class MenuBar: NSObject, NSPopoverDelegate {
    /// How the paw looks. The button is only touched when this changes: setting its picture again moves the panel that
    /// hangs from it.
    private struct Look: Equatable {
        var symbol: String
        var tint: Tint
        var description: String
    }

    /// The system's yellow, orange and red, for what's falling behind and what needs doing.
    private enum Tint { case none, due, overdue, alarm }

    private let core: HelperCore
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var pulse: Timer?
    private var pulsed = false
    private var shown: Look?
    var onCheckForUpdates: () -> Void = {}

    init(core: HelperCore) {
        self.core = core
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        let host = NSHostingController(rootView: HelperPanel(core: core, close: { [weak self] in self?.popover.close() }))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
    }

    func refresh(visible: Bool) {
        guard visible else {
            popover.close()
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            shown = nil
            beats(false)
            return
        }
        let item = self.item ?? make()
        self.item = item
        // The paw holds still while the panel is open, which shows how the scan is going itself.
        beats(core.isWorking && !popover.isShown && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        draw(item)
    }

    private func beats(_ beating: Bool) {
        if beating, pulse == nil {
            let timer = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.beat() }
            }
            RunLoop.main.add(timer, forMode: .common)
            pulse = timer
        } else if !beating {
            pulse?.invalidate()
            pulse = nil
            pulsed = false
        }
    }

    private func beat() {
        pulsed.toggle()
        if let item { draw(item) }
    }

    func popoverDidClose(_: Notification) { refresh(visible: item != nil) }

    private func make() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        return item
    }

    /// Red while a threat needs doing something about, orange or yellow for what's falling behind; while a scan gets
    /// on, it breathes.
    private func draw(_ item: NSStatusItem) {
        let tint: Tint = !core.openFindings.threats.isEmpty ? .alarm : core.urgency == .overdue ? .overdue
            : core.urgency == .due ? .due : .none
        let description = tint == .alarm ? "HealthyPaws: a threat needs your attention"
            : core.isScanning ? (core.isWorking ? "HealthyPaws: scanning"
                : core.progress?.stopping == true ? "HealthyPaws: stopping the scan" : "HealthyPaws: scan paused")
            : tint == .overdue ? "HealthyPaws: a scan is overdue"
            : tint == .due ? "HealthyPaws: a scan or an update is due" : "HealthyPaws"
        let look = Look(symbol: pulsed ? "pawprint" : "pawprint.fill", tint: tint, description: description)
        guard look != shown else { return }
        shown = look
        var image = NSImage(systemSymbolName: look.symbol, accessibilityDescription: description)
        let colour: NSColor? = switch tint {
        case .none: nil
        case .due: .systemYellow
        case .overdue: .systemOrange
        case .alarm: Theme.alarmNS
        }
        if let colour {
            image = image?.withSymbolConfiguration(.init(paletteColors: [colour]))
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }
        item.button?.image = image
        item.button?.toolTip = description
    }

    @objc private func clicked() {
        guard let button = item?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            return showMenu()
        }
        if popover.isShown {
            popover.close()
        } else {
            core.refreshAccess()
            // Still, before the panel hangs from it.
            beats(false)
            if let item { draw(item) }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "About HealthyPaws", action: #selector(about), keyEquivalent: "").target = self
        // Attaching the menu only for this click leaves the left click for the panel.
        item?.menu = menu
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    @objc private func checkForUpdates() { onCheckForUpdates() }
    @objc private func settings() { HelperDelegate.open("settings") }
    @objc private func about() { AboutWindowController.show() }
}
