import Foundation
import HealthyPawsKit
import Observation

/// The panel's tiles. The Latest Scan, Mac Health and the Dog House open their details beside it; automatic
/// protection and the definitions say all there is on the tile.
enum PanelTile: CaseIterable {
    case protection, latestScan, macHealth, dogHouse, definitions

    var title: String {
        switch self {
        case .protection: "Automatic Protection"
        case .latestScan: "Latest Scan"
        case .macHealth: "Mac Health"
        case .dogHouse: "Dog House"
        case .definitions: "Definitions"
        }
    }

    var hasDetails: Bool {
        switch self {
        case .latestScan, .macHealth, .dogHouse: true
        case .protection, .definitions: false
        }
    }
}

/// What the panel shows, all of it already known to `HelperCore`: taken from it each time it changes while the panel is
/// open, or made up for the panel's pictures.
struct PanelState: Equatable {
    var snapshot = HelperSnapshot()
    /// The scan that ended last, whether it ran to the end or was stopped.
    var latestScan: ScanRecord?
    /// The System Scan and Deep Scan, when they're due: offered beside a Quick Scan.
    var dueScans: [ScanKind] = []
    /// What's worth looking at in each of Mac Health's three groups; nil until the first look.
    var healthGroups: HealthGroups?
    /// The Dog House's newest few, read only while its details show.
    var newestInDogHouse: [DogHouseItem] = []
    /// What "2 hours ago" and "in 3 days" are counted from.
    var now = Date()

    /// Things to look at, in Mac Health's Startup Items, App Trust and Privacy.
    struct HealthGroups: Equatable {
        var startup = 0
        var apps = 0
        var privacy = 0

        init(startup: Int = 0, apps: Int = 0, privacy: Int = 0) {
            self.startup = startup
            self.apps = apps
            self.privacy = privacy
        }

        init(_ report: HealthReport) {
            startup = report.startup.count { $0.concerns.level == .warning }
            apps = report.apps.count { $0.concerns.level == .warning }
            privacy = report.privacy.count { $0.concerns.level == .warning }
        }
    }

    var health: Health { Health.of(snapshot, now: now) }
    /// The scans that are due, Quick before System before Deep.
    var dueKinds: [ScanKind] {
        let quick = Health.nextScan(snapshot, now: now)?.kind == .quick
        return (quick ? [.quick] : []) + [ScanKind.system, .fullSystem].filter(dueScans.contains)
    }
    var threats: [Finding] { snapshot.openFindings.threats }
    var otherSystems: Int { snapshot.openFindings.forOtherSystems.count }
    /// A scan is under way and not paused, which sets the pug's sparkles going.
    var isWorking: Bool { snapshot.scan.map { $0.pause == nil && !$0.stopping } ?? false }
}

extension PanelState {
    /// How things stand in `core` now.
    init(_ core: HelperCore, newestInDogHouse: [DogHouseItem]) {
        snapshot = core.snapshot
        latestScan = [core.result, core.lastScan].compactMap { $0 }.max { $0.finishedAt < $1.finishedAt }
        dueScans = core.dueScans
        healthGroups = core.healthReport.map(HealthGroups.init)
        self.newestInDogHouse = newestInDogHouse
        now = Date()
    }
}

/// One of the Next Step card's steps: what it's about, and the paw button that does it or opens its page.
struct PanelStep: Equatable {
    enum Action: Equatable {
        case scan(ScanKind)
        case open(String)
    }

    var id: String
    var symbol: String
    var palette: Palette
    var title: String
    var text: String
    var button: String
    var action: Action

    /// The icon tile's colour, kept as a name so steps compare.
    enum Palette: Equatable { case amber, orange, blue }

    /// The steps, in the order they matter. Threats come first, in a card of their own at the top of the panel; then a
    /// scan that's due, an update to HealthyPaws, what Mac Health found, and Full Disk Access.
    static func all(_ state: PanelState) -> [PanelStep] {
        let snapshot = state.snapshot
        var steps: [PanelStep] = []
        if snapshot.scan == nil, let due = Health.nextScan(snapshot, now: state.now) {
            let health = Health.scanDue(due)
            steps.append(PanelStep(id: "scan", symbol: health.symbol, palette: due.overdue ? .orange : .amber,
                                   title: health.headline, text: health.detail, button: "Run \(due.kind.title)",
                                   action: .scan(due.kind)))
        }
        if let version = snapshot.updateAvailable {
            let health = Health.appUpdate(version)
            steps.append(PanelStep(id: "update", symbol: health.symbol, palette: .blue, title: health.headline,
                                   text: health.detail, button: "Update to \(version)…", action: .open("update")))
        }
        if let health = snapshot.macHealth, health.warnings > 0 {
            steps.append(PanelStep(id: "mac-health", symbol: "stethoscope", palette: .orange,
                                   title: "\(Words.count(health.warnings, "thing")) to look at",
                                   text: "What starts by itself, and who can watch your Mac.", button: "Open Mac Health",
                                   action: .open("mac-health")))
        }
        if !snapshot.hasFullDiskAccess {
            let health = Health.needsFullDiskAccess
            // Home leads with Give Full Disk Access… while it's missing.
            steps.append(PanelStep(id: "access", symbol: health.symbol, palette: .amber, title: health.headline,
                                   text: health.detail, button: "Give Full Disk Access…", action: .open("home")))
        }
        return steps
    }
}

/// Between `HelperCore` and the panel: what it shows, which tile's details are open, and what its buttons do, which the
/// menu bar sets. The panel's pictures give it made-up states (`show(sample:)`).
@Observable
@MainActor
final class PanelModel {
    private(set) var state = PanelState()
    /// The tile whose details show beside the panel, if one does.
    var detail: PanelTile? {
        didSet { if detail != oldValue { onDetail(detail) } }
    }
    /// How tall the panel's middle may grow before it scrolls.
    var scrollHeight: CGFloat = 560

    /// What the panel's buttons do beyond it: set by the menu bar.
    @ObservationIgnored var onOpen: (String) -> Void = { _ in }
    @ObservationIgnored var onScan: (ScanKind) -> Void = { _ in }
    @ObservationIgnored var onUpdateDefinitions: () -> Void = {}
    @ObservationIgnored var onPause: () -> Void = {}
    @ObservationIgnored var onResume: () -> Void = {}
    @ObservationIgnored var onStop: () -> Void = {}
    @ObservationIgnored var onCheckForUpdates: () -> Void = {}
    @ObservationIgnored var onAbout: () -> Void = {}
    /// Shows or hides the details beside the panel: set by the menu bar.
    @ObservationIgnored var onDetail: (PanelTile?) -> Void = { _ in }

    func update(_ new: PanelState) {
        if new != state { state = new }
    }

    /// Shows a tile's details beside the panel, or hides them when they're already showing.
    func toggleDetail(_ tile: PanelTile) {
        guard tile.hasDetails else { return }
        detail = detail == tile ? nil : tile
    }

    func perform(_ action: PanelStep.Action) {
        switch action {
        case let .scan(kind): onScan(kind)
        case let .open(page): onOpen(page)
        }
    }

    #if DEBUG
    /// For the panel's pictures: a made-up state, shown as it is.
    func show(sample: PanelState) {
        state = sample
    }
    #endif
}
