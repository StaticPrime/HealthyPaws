import AppKit
import HealthyPawsKit
import PawsWire
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TabView(selection: $model.settingsTab) {
            general
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(AppModel.SettingsTab.general)
            protection
                .tabItem { Label("Protection", systemImage: "shield.lefthalf.filled") }
                .tag(AppModel.SettingsTab.protection)
            notifications
                .tabItem { Label("Notifications", systemImage: "bell") }
                .tag(AppModel.SettingsTab.notifications)
            dogHouse
                .tabItem { Label("Dog House", systemImage: "house") }
                .tag(AppModel.SettingsTab.dogHouse)
            IntegrationsView(model: model)
                .tabItem { Label("Integrations", systemImage: "puzzlepiece.extension") }
                .tag(AppModel.SettingsTab.integrations)
        }
        .frame(width: 560, height: 520)
        .glassBackdrop()
        .tint(Theme.accent)
        .disabled(model.snapshot == nil)
    }

    private func setting<Value>(_ path: WritableKeyPath<PawsSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: path] }, set: { model.settings[keyPath: path] = $0 })
    }

    private var general: some View {
        Form {
            BackdropColorSettings()
            Section {
                Toggle("Start HealthyPaws Helper at login", isOn: setting(\.startAtLogin))
                Text("The Helper does the scanning and keeps the definitions up to date. With this off, it runs, and protects your Mac, only while you’re using HealthyPaws.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Toggle("Show the paw in the menu bar", isOn: setting(\.showsMenuBarIcon))
            }
            Section {
                Toggle("Automatic Updates", isOn: Binding(get: { model.updater.automaticUpdates },
                                                          set: { model.updater.setAutomaticUpdates($0) }))
                Text("HealthyPaws installs a new version as it opens. With this off, a banner says when one is available.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Section("Full Disk Access") {
                if model.snapshot?.hasFullDiskAccess == true {
                    Label("HealthyPaws can check everywhere.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accentText)
                } else {
                    Label("HealthyPaws can’t check everywhere yet.", systemImage: "lock.fill")
                        .foregroundStyle(Theme.caution)
                    Button("Give Full Disk Access…") {
                        model.showsFullDiskAccess = true
                        openWindow(id: "main")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: Protection

    private var exclusions: some View {
        Section("Never check") {
            ForEach(model.settings.exclusions, id: \.self) { path in
                row(path, remove: "Check \(Words.path(path)) again") { model.settings.exclusions.removeAll { $0 == path } }
            }
            Button("Add Files or Folders…") { addExclusions() }
        }
    }

    private func row(_ path: String, remove label: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(Words.path(path)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(action: action) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel(label)
        }
    }

    private var protection: some View {
        let status = model.snapshot?.protection
        return Form {
            Section("What gets checked") {
                Toggle(isOn: setting(\.protectsAutomatically)) {
                    Text("Check new and changed files as they arrive")
                    Text("What the virus definitions or Apple’s rules recognise goes straight to the Dog House. Nothing is deleted.")
                }
                Toggle(isOn: setting(\.protectionIsDeep)) {
                    Text("Also check new downloads with Deep Scan’s types")
                    Text("Windows and other threats too. Uses more memory.")
                }
                .disabled(!model.settings.protectsAutomatically)
                Toggle("Network drives", isOn: setting(\.scansNetworkDisks))
                Toggle(isOn: setting(\.scansEveryFileType)) {
                    Text("Every file type")
                    Text("Photos, video, music and other files that can’t carry Mac threats too. Slower.")
                }
            }
            Section("Windows, Linux and phone malware") {
                Picker("Look for it", selection: setting(\.otherSystems)) {
                    Text("In files that arrive or get passed on").tag(OtherSystemsReach.arrivals)
                    Text("Everywhere on your Mac").tag(OtherSystemsReach.everywhere)
                }
                .pickerStyle(.radioGroup)
                Text("Files that arrive or get passed on are downloads, mail and message attachments, other disks and network drives, cloud folders and anything you scan by hand. This malware can’t harm your Mac, so it’s never moved by itself. Which scans look for it is set on the Definitions page.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            if let status, status.isOn {
                Section("Web browsers") {
                    ForEach(status.browsers) { browser in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: browser.appPath))
                                .resizable().frame(width: 24, height: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(browser.name)
                                Text(browser.folders.isEmpty ? "Its folders weren’t found" : "Downloads, cache and add-ons")
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    if status.browsers.isEmpty { Text("None found").foregroundStyle(Theme.textSecondary) }
                }
                Section("Watched places") {
                    ForEach(WatchGroup.allCases.filter { $0 != .added }, id: \.self) { group in
                        let places = status.places.filter { $0.group == group }.map(\.path).sorted()
                        if !places.isEmpty {
                            DisclosureGroup("\(group.title) (\(places.count))") {
                                ForEach(places, id: \.self) {
                                    Text(Words.path($0)).font(.caption).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                    }
                    Text("Anything downloaded or made executable elsewhere in your home folder is checked too, and so is every disk you attach.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            Section("Your folders") {
                ForEach(model.settings.watchedFolders, id: \.self) { path in
                    row(path, remove: "Stop watching \(Words.path(path))") { model.settings.watchedFolders.removeAll { $0 == path } }
                }
                Button("Add Folder…") { addWatched() }
            }
            exclusions
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func addWatched() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "HealthyPaws will also check what changes in these folders."
        panel.prompt = "Watch"
        guard panel.runModal() == .OK else { return }
        model.settings.watchedFolders += panel.urls.map(\.path).filter { !model.settings.watchedFolders.contains($0) }
    }

    // MARK: Notifications

    private var notifications: some View {
        Form {
            Section("Reminders") {
                Toggle(isOn: setting(\.remindsWithNotifications)) {
                    Text("Notifications")
                    Text("When a scan is due or overdue, or the definitions are out of date.")
                }
                Toggle(isOn: setting(\.remindsWithPopUps)) {
                    Text("Ask to scan in a pop-up")
                    Text("When a System Scan or a Deep Scan is well past due. At most once a day.")
                }
            }
            Section {
                Text("You’re always told about threats. macOS’s own settings for notifications are under System Settings ▸ Notifications ▸ HealthyPaws Helper.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func addExclusions() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "HealthyPaws won’t check what you choose. Only exclude what you trust."
        panel.prompt = "Never Check"
        guard panel.runModal() == .OK else { return }
        let new = panel.urls.map(\.path).filter { !model.settings.exclusions.contains($0) }
        model.settings.exclusions += new
    }

    private var dogHouse: some View {
        Form {
            Section {
                Picker("Delete what’s in the Dog House", selection: setting(\.emptiesDogHouseAfterDays)) {
                    ForEach(PawsSettings.dogHouseChoices, id: \.self) { days in
                        Text(days == 0 ? "Never" : "After \(days) days").tag(days)
                    }
                }
                Text("What’s in the Dog House can’t run, and stays until you delete it unless you choose otherwise.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
