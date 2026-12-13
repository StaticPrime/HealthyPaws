import HealthyPawsKit
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
            VStack(spacing: 8) {
                HelperBanner(model: model)
                // Home says so itself.
                if model.page != .home { UpdateBanner(model: model) }
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background { SceneBackdrop(page: model.page) }
        .background(HiddenUntilOpened(isOpen: model.hasOpened))
        // The backdrops are dark whatever the Mac's look; the sheets below still follow it.
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 1000, minHeight: 640)
        .tint(Theme.tint)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: model.page)
        .sheet(isPresented: $model.showsFullDiskAccess) { FullDiskAccessView(model: model) }
        .sheet(item: $model.editing) { draft in ScanEditor(model: model, draft: draft) }
        // An update that began as HealthyPaws opened shows in the splash screen instead.
        .sheet(isPresented: Binding(get: { model.updater.stage != .idle && !model.updater.isOpeningUpdate },
                                    set: { if !$0 { model.updater.cancel() } })) {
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
}

/// Said across the top when HealthyPaws Helper can't be used.
private struct HelperBanner: View {
    let model: AppModel

    var body: some View {
        switch model.helper {
        case .enabled:
            EmptyView()
        case .needsApproval:
            BackdropNote(symbol: "exclamationmark.triangle.fill",
                         text: "HealthyPaws Helper is switched off in System Settings ▸ General ▸ Login Items & Extensions, so HealthyPaws can’t scan.") {
                Button("Open Login Items") { HelperRegistration.openLoginItemsSettings() }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
        case let .failed(reason):
            BackdropNote(symbol: "exclamationmark.triangle.fill", text: "HealthyPaws Helper couldn’t be set up: \(reason)")
                .padding(.horizontal, 24)
                .padding(.top, 10)
        }
    }
}
