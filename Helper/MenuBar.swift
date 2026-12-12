import AppKit
import HealthyPawsKit
import SwiftUI

/// The paw in the menu bar. A click opens the panel (`HelperPanel`), whose tiles open their details (`PanelDetailView`)
/// beside it; a right-click, or a Control-click, the menu.
@MainActor
final class MenuBar: NSObject {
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
    private let model = PanelModel()
    private var item: NSStatusItem?
    private lazy var panel = PanelWindow(content: { [unowned self] in
        PanelHostingController.make(HelperPanel(model: model))
    }, side: { [unowned self] in
        PanelHostingController.make(PanelDetailView(model: model))
    })
    private var pulse: Timer?
    private var pulsed = false
    private var shown: Look?
    /// The Dog House's newest, read when its details open, and History's revision then: they're read again only after
    /// it changes.
    private var newest: (revision: Int, items: [DogHouseItem])?
    var onCheckForUpdates: () -> Void = {}

    init(core: HelperCore) {
        self.core = core
        super.init()
        panel.onClose = { [weak self] in
            guard let self else { return }
            item?.button?.highlight(false)
            model.detail = nil
            paw()
        }
        panel.onSideEscape = { [weak self] in self?.model.detail = nil }
        model.onDetail = { [weak self] tile in
            guard let self else { return }
            if tile == .dogHouse { update() }
            if tile == nil { panel.closeSide() } else { panel.showSide() }
        }
        model.onOpen = { [weak self] page in
            self?.closePanel()
            HelperDelegate.open(page)
        }
        model.onScan = { [weak self] kind in _ = self?.core.startScan(ScanRequest(kind: kind)) }
        model.onUpdateDefinitions = { [weak self] in self?.core.updateDefinitions() }
        model.onPause = { [weak self] in self?.core.pauseScan() }
        model.onResume = { [weak self] in self?.core.resumeScan() }
        model.onStop = { [weak self] in self?.core.stopScan() }
        model.onCheckForUpdates = { [weak self] in
            self?.closePanel()
            self?.onCheckForUpdates()
        }
        model.onAbout = { [weak self] in
            self?.closePanel()
            AboutWindowController.show()
        }
    }

    func refresh(visible: Bool) {
        guard visible else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            shown = nil
            beats(false)
            closePanel()
            return
        }
        if item == nil { item = make() }
        // What the panel shows is gathered only while it's open.
        if panel.isOpen { update() }
        paw()
    }

    /// The paw holds still while the panel is open, which shows how the scan is going itself.
    private func paw() {
        guard let item else { return }
        beats(core.isWorking && !panel.isOpen && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        draw(item)
    }

    /// Hands the panel what `HelperCore` knows now.
    private func update() {
        var newest: [DogHouseItem] = []
        if model.detail == .dogHouse {
            if self.newest?.revision != core.revision {
                self.newest = (core.revision, Array(((try? core.dogHouse.items()) ?? []).prefix(3)))
            }
            newest = self.newest?.items ?? []
        }
        model.update(PanelState(core, newestInDogHouse: newest))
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
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { return showMenu() }
        if panel.isOpen {
            closePanel()
        } else {
            showPanel()
        }
    }

    /// Opens the panel under the paw, never taller than the room below the menu bar.
    private func showPanel() {
        guard let item, let button = item.button else { return }
        core.refreshAccess()
        update()
        model.scrollHeight = min(600, PanelWindow.room(on: button.window?.screen) - 130)
        // Still, before the panel hangs from it.
        beats(false)
        draw(item)
        panel.show(under: button)
        // Once the click that opened it is done with the button, which would take its highlight away.
        DispatchQueue.main.async { [weak self] in
            if self?.panel.isOpen == true { self?.item?.button?.highlight(true) }
        }
    }

    private func closePanel() {
        panel.close()
    }

    private func showMenu() {
        closePanel()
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
