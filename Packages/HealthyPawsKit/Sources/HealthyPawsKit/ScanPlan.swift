import Foundation

/// Where a scan looks, step by step.
public struct ScanPlan: Sendable, Equatable {
    public struct Step: Sendable, Equatable {
        public var step: ScanStep
        /// Files and folders to go through.
        public var roots: [String]
        /// Folders inside the roots that an earlier step has been through already.
        public var skipping: [String]

        public init(step: ScanStep, roots: [String], skipping: [String] = []) {
            self.step = step
            self.roots = roots
            self.skipping = skipping
        }
    }

    public var steps: [Step]

    public init(steps: [Step]) { self.steps = steps }

    /// What the plan needs to know about the Mac.
    public struct Mac: Sendable {
        public var home: String
        public var startupItems: [String]
        public var runningPrograms: [String]
        public var volumes: [Volumes.Volume]
        /// The root of the startup disk's writable volume.
        public var disk: String
        /// Where a Quick Scan looks.
        public var places: [WatchedPlace] = []

        public init(home: String, startupItems: [String], runningPrograms: [String], volumes: [Volumes.Volume],
                    disk: String = TreeWalker.dataVolume) {
            self.home = home
            self.startupItems = startupItems
            self.runningPrograms = runningPrograms
            self.volumes = volumes
            self.disk = disk
        }
    }

    static let browserData = ["Library/Application Support/Google", "Library/Application Support/BraveSoftware",
                              "Library/Application Support/Microsoft Edge", "Library/Application Support/Firefox",
                              "Library/Application Support/Mozilla", "Library/Application Support/Arc",
                              "Library/Application Support/Vivaldi", "Library/Application Support/Chromium",
                              "Library/Application Support/com.operasoftware.Opera", "Library/Caches/Google",
                              "Library/Caches/BraveSoftware", "Library/Caches/Microsoft Edge", "Library/Caches/Firefox",
                              "Library/Caches/Mozilla", "Library/Caches/com.apple.Safari", "Library/Safari",
                              "Library/Containers/com.apple.Safari/Data/Library"]

    /// How much of the Mac a scan goes through.
    public enum Reach: Sendable, Equatable {
        case highRisk, wholeMac
        case chosen([String])
    }

    public static func reach(of request: ScanRequest, settings: PawsSettings) -> Reach {
        switch request.kind {
        case .quick: .highRisk
        case .system, .fullSystem: .wholeMac
        case .files: .chosen(request.paths)
        case .profile:
            switch settings.profile(request.profile)?.target {
            case .wholeMac: .wholeMac
            case .highRisk: .highRisk
            case .chosen, nil: .chosen(settings.profile(request.profile)?.paths ?? [])
            }
        }
    }

    public static func make(_ request: ScanRequest, settings: PawsSettings, mac: Mac) -> ScanPlan {
        switch reach(of: request, settings: settings) {
        case let .chosen(paths):
            return ScanPlan(steps: [Step(step: .files, roots: paths.map(TreeWalker.usualPath))])
        case .highRisk:
            return quick(mac)
        case .wholeMac:
            break
        }
        let applications = ["/Applications", mac.home + "/Applications"]
        let browsers = browserData.map { mac.home + "/" + $0 }
        let disks = mac.volumes.filter { settings.scansNetworkDisks || !$0.isNetwork }.map(\.path)
        var steps = [
            Step(step: .startupItems, roots: mac.startupItems),
            Step(step: .runningPrograms, roots: mac.runningPrograms),
            Step(step: .applications, roots: applications),
            Step(step: .browsers, roots: browsers),
            Step(step: .files, roots: [mac.disk], skipping: applications + browsers),
        ]
        if !disks.isEmpty { steps.append(Step(step: .disks, roots: disks)) }
        return ScanPlan(steps: steps)
    }

    /// What starts and runs, then the high-risk places, and the disk images that are mounted.
    private static func quick(_ mac: Mac) -> ScanPlan {
        // A place inside another of the same step is gone through with it.
        func roots(_ wanted: (WatchGroup) -> Bool) -> [String] {
            mac.places.filter { wanted($0.group) }.map(\.path).sorted { $0.utf8.count < $1.utf8.count }
                .reduce(into: []) { kept, path in
                    if !kept.contains(where: { ProtectionFilter.holds($0, path) }) { kept.append(path) }
                }
        }
        let applications = roots { $0 == .applications }
        let browsers = roots { $0 == .browsers }
        var steps = [
            Step(step: .startupItems, roots: mac.startupItems),
            Step(step: .runningPrograms, roots: mac.runningPrograms),
            Step(step: .applications, roots: applications),
            Step(step: .browsers, roots: browsers),
            Step(step: .files, roots: roots { $0 != .applications && $0 != .browsers }, skipping: applications + browsers),
        ]
        if !mac.volumes.isEmpty { steps.append(Step(step: .disks, roots: mac.volumes.map(\.path))) }
        return ScanPlan(steps: steps)
    }
}
