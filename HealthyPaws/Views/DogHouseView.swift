import HealthyPawsKit
import SwiftUI

/// What has been moved out of harm's way, to put back or delete.
struct DogHouseView: View {
    let model: AppModel
    @State private var selection: Set<UUID> = []
    @State private var order = [KeyPathComparator(\DogHouseItem.date, order: .reverse)]
    @State private var search = ""
    @State private var restoring: [DogHouseItem] = []
    @State private var deleting: [DogHouseItem] = []

    private var items: [DogHouseItem] {
        let all = model.dogHouse.sorted(using: order)
        guard !search.isEmpty else { return all }
        return all.filter { $0.originalPath.localizedCaseInsensitiveContains(search) || $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var chosen: [DogHouseItem] { items.filter { selection.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                PageTitle("Dog House")
                Spacer(minLength: 20)
                if !model.dogHouse.isEmpty { PageSearchField(prompt: "Name or threat", text: $search) }
            }
            if model.dogHouse.isEmpty {
                empty
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 10) {
                    Button("Restore…") { restoring = chosen }.disabled(chosen.isEmpty)
                    Button("Delete…") { deleting = chosen }.disabled(chosen.isEmpty)
                    Spacer(minLength: 10)
                    Button("Delete All…") { deleting = model.dogHouse }
                }
                .buttonStyle(PillButtonStyle())
                if model.dogHouse.contains(where: { StealerAdvice.applies(to: $0.name) }) {
                    StealerAdviceView(isOpen: false)
                }
                ListPanel { table }
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 22)
        .padding(.bottom, 24)
        // `presenting` hands the buttons what was chosen, whatever closing the question does first.
        .confirmationDialog("Put \(Words.count(restoring.count, "item")) back?",
                            isPresented: Binding(get: { !restoring.isEmpty }, set: { if !$0 { restoring = [] } }),
                            presenting: restoring) { items in
            Button("Restore") { model.perform(.restore(items: items.map(\.id), alwaysAllow: false)) }
            if !Self.onlyStartup(items) {
                Button("Restore and Always Allow") { model.perform(.restore(items: items.map(\.id), alwaysAllow: true)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { items in
            if Self.onlyStartup(items) {
                Text("You removed \(items.count == 1 ? "this" : "these") from what starts by itself. Once back, \(items.count == 1 ? "it starts" : "they start") again the next time you log in or restart your Mac.")
            } else {
                Text("HealthyPaws flagged \(items.count == 1 ? "this as a threat" : "these as threats"). Only restore what you know is safe. Always Allow stops it being flagged again.")
            }
        }
        .confirmationDialog("Delete \(Words.count(deleting.count, "item")) for good?",
                            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
                            presenting: deleting) { items in
            Button("Delete", role: .destructive) { model.perform(.delete(items: items.map(\.id))) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This can’t be undone.")
        }
    }

    /// Startup items removed in Mac Health weren't flagged, so there's nothing to always allow.
    private static func onlyStartup(_ items: [DogHouseItem]) -> Bool {
        items.allSatisfy { $0.source == .startupItem }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            IconTile(symbol: "house.fill", palette: .amber, size: 48)
            Text("The Dog House is empty")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.onBackdrop)
            Text("Files HealthyPaws moves out of harm’s way wait here. You can put them back or delete them.")
                .foregroundStyle(Theme.onBackdropSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .backdropCard()
    }

    private var table: some View {
        Table(items, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.fileName) { item in
                Label(item.fileName, systemImage: item.isFolder ? "app" : "doc")
                    .help(Words.path(item.originalPath))
            }
            .width(min: 100, ideal: 150)
            TableColumn("Threat", value: \.name)
                .width(min: 100, ideal: 140)
            TableColumn("Was in", value: \.originalPath) { item in
                Text(Words.path((item.originalPath as NSString).deletingLastPathComponent))
                    .truncationMode(.middle)
                    .help(Words.path(item.originalPath))
            }
            .width(min: 80, ideal: 120)
            TableColumn("Date", value: \.date) { item in
                Text(item.date, format: .dateTime.day().month().year())
            }
            .width(min: 80, ideal: 95)
            TableColumn("Size", value: \.size) { item in
                Text(item.size, format: .byteCount(style: .file))
            }
            .width(min: 55, ideal: 75)
            TableColumn("Found by", value: \.source.title)
                .width(min: 80, ideal: 120)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let picked = model.dogHouse.filter { ids.contains($0.id) }
            if !picked.isEmpty {
                Button("Restore…") { restoring = picked }
                Button("Delete…") { deleting = picked }
            }
        }
        .onDeleteCommand { deleting = chosen }
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
    }
}
