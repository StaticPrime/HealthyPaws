import HealthyPawsKit
import PawsWire
import SwiftUI

/// The scans there are, built in and the person's own: what each checks, what for, and when.
struct ProfilesView: View {
    let model: AppModel
    @State private var deleting: ScanProfile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle("Profiles")
                if model.snapshot != nil {
                    heading("Built in")
                    quick
                    builtIn(.system, "Your whole Mac and attached disks", "desktopcomputer", .blue,
                            model.settings.systemTypes, model.settings.systemTiming)
                    builtIn(.fullSystem, "Your whole Mac, with the most definitions", "scope", .violet,
                            model.settings.deepTypes, model.settings.deepTiming)
                    HStack {
                        heading("Yours")
                        Spacer()
                        Button("New Profile…") { model.newProfile() }
                            .buttonStyle(PillButtonStyle())
                    }
                    .padding(.top, 12)
                    if model.settings.profiles.isEmpty {
                        Text("Make a profile to check what you choose, when you choose, for what you choose.")
                            .foregroundStyle(Theme.onBackdropSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                            .backdropCard(radius: 18)
                    }
                    ForEach(model.settings.profiles) { own($0) }
                } else {
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text("Waking HealthyPaws Helper…").font(.title3).foregroundStyle(Theme.onBackdropSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 22)
            .padding(.bottom, 30)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { profile in
            Button("Delete Profile", role: .destructive) { model.delete(profile) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its past scans stay in History.")
        }
    }

    private var busy: Bool { model.snapshot?.scan != nil }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(Theme.onBackdrop)
            .accessibilityAddTraits(.isHeader)
    }

    private var quick: some View {
        row("bolt.fill", .green, "Quick Scan",
            ["Where malware usually lands, starts from and hides", "Mac threats only, so it stays quick"]) {
            Button("Run") { model.scan(.quick) }.disabled(busy)
        }
    }

    private func builtIn(_ kind: ScanKind, _ what: String, _ symbol: String, _ palette: TilePalette,
                         _ types: Set<SignatureType>, _ timing: ScanTiming) -> some View {
        row(symbol, palette, kind.title,
            [what, Self.checks(types), Self.when(timing, or: "wanted \(Words.every(timing.every))")]) {
            Button("Edit…") { model.edit(kind) }
            Button("Run") { model.scan(kind) }.disabled(busy)
        }
    }

    private func own(_ profile: ScanProfile) -> some View {
        row("slider.horizontal.3", .teal, profile.name,
            [Self.what(profile), Self.checks(profile.types), Self.when(profile.timing, or: "run when you choose")]) {
            Button { deleting = profile } label: { Image(systemName: "trash") }
                .accessibilityLabel("Delete \(profile.name)")
            Button("Edit…") { model.edit(profile) }
            Button("Run") { model.scan(profile: profile) }.disabled(busy)
        }
    }

    /// A scan's card: its tile, its name, what it checks, what for and when, and its buttons as frosted pills.
    private func row(_ symbol: String, _ palette: TilePalette, _ title: String, _ lines: [String],
                     @ViewBuilder buttons: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 14) {
            IconTile(symbol: symbol, palette: palette, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.onBackdrop)
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { buttons() }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .backdropCard(radius: 18)
        .accessibilityElement(children: .contain)
    }

    static func what(_ profile: ScanProfile) -> String {
        switch profile.target {
        case .wholeMac: "Your whole Mac and attached disks"
        case .highRisk: "Where malware usually lands, starts from and hides"
        case .chosen:
            profile.paths.count > 2 ? "\(profile.paths.count) files and folders"
                : profile.paths.map(Words.path).formatted(.list(type: .and))
        }
    }

    static func checks(_ types: Set<SignatureType>) -> String {
        if types.isEmpty { return "Mac threats only" }
        if types.isSuperset(of: SignatureType.deepChoices) { return "Every type of threat" }
        return (["Mac threats"] + types.sorted().map(\.title)).joined(separator: " · ")
    }

    /// When it starts by itself, with the next time; or how it's otherwise run.
    static func when(_ timing: ScanTiming, or otherwise: String) -> String {
        guard timing.isOn else { return "Not scheduled: \(otherwise)" }
        let next = timing.next(after: Date()).map {
            " · next \($0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))"
        } ?? ""
        return Words.timing(timing) + next
    }
}

/// Changes what a scan checks, what for and when. The built-in scans always go through the whole Mac. It follows the
/// Mac's light or dark look: Save is a deep green that its white words read on at 5.5:1 or better as macOS draws it, the
/// switches are filled with the window's tint, and the other buttons are written in the green for words (5:1 or better).
struct ScanEditor: View {
    let model: AppModel
    @State var draft: ScanDraft

    private var isOwn: Bool { draft.subject == .profile }
    private var isReady: Bool {
        guard isOwn else { return true }
        return !draft.profile.name.trimmingCharacters(in: .whitespaces).isEmpty
            && (draft.profile.target != .chosen || !draft.profile.paths.isEmpty)
    }

    private var title: String { isOwn ? (draft.isNew ? "New Profile" : "Edit Profile") : draft.profile.name }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                if isOwn {
                    Section {
                        TextField("Name", text: $draft.profile.name, prompt: Text("Downloads and Desktop"))
                    }
                    what
                }
                checks
                when
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { model.editing = nil }
                    .keyboardShortcut(.cancelAction)
                    .tint(Theme.accentText)
                Button("Save") { model.save(draft) }
                    .glassButton(prominent: true)
                    .tint(Theme.buttonBottom)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isReady)
            }
            .padding(14)
        }
        .frame(width: 540, height: 620)
        .tint(Theme.tint)
        .navigationTitle(title)
    }

    /// The scan's tile and name, which a sheet has no title bar to show.
    private var header: some View {
        let (symbol, palette): (String, TilePalette) = switch draft.subject {
        case .system: ("desktopcomputer", .blue)
        case .deep: ("scope", .violet)
        case .profile: ("slider.horizontal.3", .teal)
        }
        return HStack(spacing: 12) {
            IconTile(symbol: symbol, palette: palette, size: 36)
            Text(title)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
    }

    private var what: some View {
        Section("What it checks") {
            Picker("Check", selection: $draft.profile.target) {
                Text("Files, folders and disks I choose").tag(ScanProfile.Target.chosen)
                Text("Where malware usually lands").tag(ScanProfile.Target.highRisk)
                Text("My whole Mac and attached disks").tag(ScanProfile.Target.wholeMac)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if draft.profile.target == .chosen {
                ForEach(draft.profile.paths, id: \.self) { path in
                    HStack {
                        Text(Words.path(path)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { draft.profile.paths.removeAll { $0 == path } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .tint(Theme.accentText)
                            .accessibilityLabel("Remove \(Words.path(path))")
                    }
                }
                Button("Add Files, Folders or Disks…") { choose() }
                    .tint(Theme.accentText)
            }
        }
    }

    private var checks: some View {
        Section {
            Text("Mac threats are always checked.").foregroundStyle(Theme.textSecondary)
            ForEach(SignatureType.deepChoices, id: \.self) { type in
                Toggle(isOn: Binding(get: { draft.profile.types.contains(type) }, set: { on in
                    if on { draft.profile.types.insert(type) } else { draft.profile.types.remove(type) }
                })) {
                    Text(type.title)
                    Text(type.explanation).foregroundStyle(Theme.textSecondary)
                }
            }
        } header: {
            HStack {
                Text("Also checks for")
                Spacer()
                Button("All") { draft.profile.types = Set(SignatureType.deepChoices) }
                Button("None") { draft.profile.types = [] }
            }
            .controlSize(.small)
            .tint(Theme.accentText)
        }
    }

    private var when: some View {
        Section("When") {
            Toggle("Start it by itself", isOn: $draft.profile.timing.isOn)
            // For the built-in scans how often also says when they're due.
            if draft.profile.timing.isOn || !isOwn {
                Picker("How often", selection: $draft.profile.timing.every) {
                    Text("Every day").tag(ScanTiming.Frequency.day)
                    Text("Every week").tag(ScanTiming.Frequency.week)
                    Text("Every month").tag(ScanTiming.Frequency.month)
                }
            }
            if draft.profile.timing.isOn {
                if draft.profile.timing.every == .week {
                    Picker("On", selection: $draft.profile.timing.weekday) {
                        ForEach(Array(Calendar.current.weekdaySymbols.enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index + 1)
                        }
                    }
                }
                if draft.profile.timing.every == .month {
                    Picker("On the", selection: $draft.profile.timing.day) {
                        ForEach(1 ... 28, id: \.self) { Text(Words.ordinal($0)).tag($0) }
                    }
                }
                DatePicker("At", selection: time, displayedComponents: .hourAndMinute)
                Text("It starts when its time comes, as long as your Mac is on and you’re logged in.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var time: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: draft.profile.timing.hour, minute: draft.profile.timing.minute, second: 0,
                                  of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            (draft.profile.timing.hour, draft.profile.timing.minute) = (parts.hour ?? 12, parts.minute ?? 0)
        })
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose what this profile checks."
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        draft.profile.paths += panel.urls.map(\.path).filter { !draft.profile.paths.contains($0) }
    }
}
