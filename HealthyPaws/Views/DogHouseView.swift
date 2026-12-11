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
        Group {
            if model.dogHouse.isEmpty {
                ContentUnavailableView {
                    Label("The Dog House is empty", systemImage: "house")
                } description: {
                    Text("Files HealthyPaws moves out of harm’s way wait here. You can put them back or delete them.")
                }
            } else {
                VStack(spacing: 0) {
                    if model.dogHouse.contains(where: { StealerAdvice.applies(to: $0.name) }) {
                        StealerAdviceView(isOpen: false).padding(12)
                    }
                    table
                }
                .searchable(text: $search, prompt: "Name or threat")
                .toolbar {
                    ToolbarItemGroup {
                        Button("Restore…") { restoring = chosen }.disabled(chosen.isEmpty)
                        Button("Delete…") { deleting = chosen }.disabled(chosen.isEmpty)
                        Button("Delete All…") { deleting = model.dogHouse }
                    }
                }
            }
        }
        // `presenting` hands the buttons what was chosen, whatever closing the question does first.
        .confirmationDialog("Put \(Words.count(restoring.count, "item")) back?",
                            isPresented: Binding(get: { !restoring.isEmpty }, set: { if !$0 { restoring = [] } }),
                            presenting: restoring) { items in
            Button("Restore") { model.perform(.restore(items: items.map(\.id), alwaysAllow: false)) }
            Button("Restore and Always Allow") { model.perform(.restore(items: items.map(\.id), alwaysAllow: true)) }
            Button("Cancel", role: .cancel) {}
        } message: { items in
            Text("HealthyPaws flagged \(items.count == 1 ? "this as a threat" : "these as threats"). Only restore what you know is safe. Always Allow stops it being flagged again.")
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

    private var table: some View {
        Table(items, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.fileName) { item in
                Label(item.fileName, systemImage: item.isFolder ? "app" : "doc")
                    .help(Words.path(item.originalPath))
            }
            .width(min: 120, ideal: 200)
            TableColumn("Threat", value: \.name)
                .width(min: 120, ideal: 190)
            TableColumn("Was in", value: \.originalPath) { item in
                Text(Words.path((item.originalPath as NSString).deletingLastPathComponent))
                    .truncationMode(.middle)
                    .help(Words.path(item.originalPath))
            }
            .width(min: 100, ideal: 170)
            TableColumn("Date", value: \.date) { item in
                Text(item.date, format: .dateTime.day().month().year())
            }
            .width(min: 80, ideal: 100)
            TableColumn("Size", value: \.size) { item in
                Text(item.size, format: .byteCount(style: .file))
            }
            .width(min: 60, ideal: 80)
            TableColumn("Found by", value: \.source.title)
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
    }
}
