import HealthyPawsKit
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { Optional(model.page) }, set: { model.page = $0 ?? .home })) {
                ForEach(AppModel.Page.allCases) { page in
                    Label(page.title, systemImage: page.symbol)
                        .badge(badge(page))
                        .tag(page)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { openSettings() } label: {
                    Label("Settings", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 260)
        } detail: {
            VStack(spacing: 0) {
                HelperBanner(model: model)
                // Home says so itself.
                if model.page != .home { UpdateBanner(model: model) }
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.canvas)
            .navigationTitle(model.page.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { model.scan(.quick) } label: { Label("Quick Scan", systemImage: "bolt") }
                        .labelStyle(.titleAndIcon)
                        .help("Check where malware usually lands")
                        .disabled(busy)
                    Button { model.chooseFiles() } label: { Label("Scan Files", systemImage: "doc.badge.plus") }
                        .labelStyle(.titleAndIcon)
                        .help("Choose files and folders to check")
                        .disabled(busy)
                }
            }
        }
        .frame(minWidth: 860, minHeight: 600)
        .tint(Theme.accent)
        .sheet(isPresented: $model.showsFullDiskAccess) { FullDiskAccessView(model: model) }
        .sheet(item: $model.editing) { draft in ScanEditor(model: model, draft: draft) }
        .sheet(isPresented: Binding(get: { model.updater.stage != .idle }, set: { if !$0 { model.updater.cancel() } })) {
            UpdateSheet(updater: model.updater)
        }
        .alert("HealthyPaws", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
        .onChange(of: model.wantsSettings, initial: true) {
            guard model.wantsSettings else { return }
            model.wantsSettings = false
            openSettings()
        }
    }

    /// Whether there's no starting a scan just now.
    private var busy: Bool { model.snapshot == nil || model.snapshot?.scan != nil }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .home: HomeView(model: model)
        case .scan: ScanView(model: model)
        case .macHealth: MacHealthView(model: model)
        case .profiles: ProfilesView(model: model)
        case .statistics: StatisticsView(model: model)
        case .dogHouse: DogHouseView(model: model)
        case .history: HistoryView(model: model)
        case .definitions: DefinitionsView(model: model)
        }
    }

    private func badge(_ page: AppModel.Page) -> Int {
        switch page {
        case .scan: model.openFindings.count
        case .macHealth: model.snapshot?.macHealth?.warnings ?? 0
        case .dogHouse: model.snapshot?.dogHouseCount ?? 0
        default: 0
        }
    }
}

/// Said across the top when HealthyPaws Helper can't be used.
private struct HelperBanner: View {
    let model: AppModel

    var body: some View {
        switch model.helper {
        case .enabled:
            EmptyView()
        case .needsApproval:
            banner("HealthyPaws Helper is switched off in System Settings ▸ General ▸ Login Items & Extensions, so HealthyPaws can’t scan.") {
                Button("Open Login Items") { HelperRegistration.openLoginItemsSettings() }
            }
        case let .failed(reason):
            banner("HealthyPaws Helper couldn’t be set up: \(reason)") { EmptyView() }
        }
    }

    private func banner(_ text: String, @ViewBuilder button: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            button()
        }
        .padding(12)
        .background(Theme.caution.opacity(0.12))
    }
}

/// A panel that things sit on.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.divider))
    }
}

/// The HealthyPaws pug.
struct Pug: View {
    var size: CGFloat

    var body: some View {
        Image("Pug")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
