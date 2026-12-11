import AppKit
import HealthyPawsKit
import PawsWire
import PuggleLink
import UserNotifications

/// Something to tell the person, besides what the window and the paw show.
nonisolated enum Notice: Sendable {
    /// A scan found some.
    case threats(Int)
    /// This many files hold other systems' malware, which waits to be decided about without any fuss.
    case otherSystems(Int)
    /// Automatic protection moved these to the Dog House.
    case moved([DogHouseItem])
    /// It found something and left it where it is.
    case attention([Finding], reason: String?)
    /// A drive was attached and is being checked.
    case disk(String)
    case reminder(Reminder)
    /// New ways for something to run by itself.
    case appeared([StartupEntry])
    /// GuardDog or PMail is on this Mac, and nobody has said whether the two should work together.
    case askToLink(LinkCaller)
    /// It was answered, there or here.
    case linkAnswered(LinkCaller)
}

/// HealthyPaws' notifications and pop-ups, and what their buttons do.
@MainActor
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let restore = "restore", scan = "scan", scanDisk = "scanDisk"
    private let core: HelperCore
    private let popUp = FloatingAlert()
    /// One window for each app that's asked about.
    private var questions: [LinkCaller: FloatingAlert] = [:]
    private let center = UNUserNotificationCenter.current()

    init(core: HelperCore) {
        self.core = core
        super.init()
        func category(_ name: String, _ id: String, _ title: String) -> UNNotificationCategory {
            UNNotificationCategory(identifier: name, actions: [UNNotificationAction(identifier: id, title: title)],
                                   intentIdentifiers: [])
        }
        center.setNotificationCategories([category("moved", Self.restore, "Restore"),
                                          category("due", Self.scan, "Scan Now"),
                                          category("disk", Self.scanDisk, "Scan Whole Disk")])
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func ask(about partner: LinkCaller) {
        let alert = questions[partner] ?? FloatingAlert()
        questions[partner] = alert
        let what = partner == .guardDog
            ? "GuardDog can send HealthyPaws programs to scan, and HealthyPaws can ask GuardDog what a program has been "
                + "connecting to, or have it cut off once you confirm."
            : "PMail can have HealthyPaws scan attachments before you open them, and check new mail for phishing."
        alert.show("\(partner.name) is on this Mac. Should HealthyPaws work with it?",
                   what + " Nothing leaves your Mac. You can change this later in Settings ▸ Integrations.",
                   buttons: [("Turn On", { [weak self] in self?.core.setIntegration(partner, true) }),
                             ("No Thanks", { [weak self] in self?.core.setIntegration(partner, false) })])
    }

    func tell(_ notice: Notice) {
        switch notice {
        case let .threats(count):
            post("threats", count == 1 ? "HealthyPaws found a threat" : "HealthyPaws found \(count) threats",
                 "Open HealthyPaws to move what was found to the Dog House.", category: "attention")
        case let .otherSystems(count):
            post("other-systems",
                 count == 1 ? "A file holds malware for another system" : "\(count) files hold malware for other systems",
                 "It won’t harm this Mac, so nothing was moved. Open HealthyPaws to decide what to do.",
                 category: "attention", quiet: true)
        case let .moved(items):
            guard let first = items.first else { return }
            let title = items.count == 1 ? "\(first.fileName) is in the Dog House"
                : "\(items.count) threats are in the Dog House"
            let body = items.count == 1 ? Threats.summary(name: first.name, source: first.source) + " It can’t run there."
                : items.prefix(3).map(\.fileName).joined(separator: ", ") + ". They can’t run there."
            post("moved-\(first.id.uuidString)", title, body, category: "moved",
                 info: ["items": items.map(\.id.uuidString)])
        case let .attention(findings, reason):
            guard let finding = findings.first(where: AutomaticMoves.isCertain) ?? findings.first else { return }
            let more = findings.count > 1 ? " and \(findings.count - 1) more" : ""
            let certain = AutomaticMoves.isCertain(finding)
            post("attention-\(finding.id.uuidString)",
                 certain ? "\(finding.fileName)\(more) needs your attention"
                     : "\(finding.fileName)\(more) looks suspicious",
                 (reason ?? Threats.summary(name: finding.name, source: finding.source)) + " Open HealthyPaws to decide.",
                 category: "attention")
        case let .disk(path):
            post("disk-\(path)", "Checking \((path as NSString).lastPathComponent)",
                 "Programs, installers and archives on it are checked for Mac threats.", category: "disk",
                 info: ["path": path])
        case let .reminder(reminder):
            remind(reminder)
        case let .askToLink(partner):
            ask(about: partner)
        case let .linkAnswered(partner):
            questions[partner]?.close()
        case let .appeared(entries):
            guard let first = entries.first else { return }
            let browser = [.browserExtension, .nativeHelper, .browserPolicy].contains(first.kind)
            let title = browser ? "Something was added to your browser" : "Something new starts by itself"
            let more = entries.count > 1 ? " and \(entries.count - 1) more" : ""
            post("health-\(first.identity)", title, "\(first.name)\(more). Open HealthyPaws to see what it is.",
                 category: "health")
        }
    }

    private func remind(_ reminder: Reminder) {
        if reminder.subject == .definitions {
            return post("definitions", "The virus definitions are out of date",
                        "They haven’t updated in \(reminder.days) days. HealthyPaws keeps trying.", category: "info")
        }
        let kind: ScanKind = reminder.subject == .fullScan ? .fullSystem : .system
        let never = (kind == .fullSystem ? core.lastFullScan : core.lastSystemScan) == nil
        let last = never ? "You haven’t run one yet." : "The last one was \(reminder.days) days ago."
        switch reminder.form {
        case .notification:
            post("due-\(kind.rawValue)", "A \(kind.title) is \(reminder.urgency == .overdue ? "overdue" : "due")",
                 last, category: "due", info: ["kind": kind.rawValue])
        case .popUp:
            let what = kind == .system ? "It checks your whole Mac and attached disks."
                : "It’s the most thorough check of your whole Mac."
            popUp.show("Run a \(kind.title) now?", "\(last) \(what)", buttons: [
                ("Scan Now", { [weak self] in self?.start(ScanRequest(kind: kind)) }),
                ("Remind Me Tomorrow", {}),
            ])
        }
    }

    private func post(_ id: String, _ title: String, _ body: String, category: String, quiet: Bool = false,
                      info: [String: Any] = [:]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = quiet ? nil : .default
        content.categoryIdentifier = category
        content.userInfo = info
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    private func start(_ request: ScanRequest) {
        _ = core.startScan(request)
        HelperDelegate.open("scan")
    }

    private func chose(_ action: String, category: String, items: [UUID], kind: ScanKind?, path: String?) {
        switch action {
        case Self.restore:
            Task {
                guard let error = await core.handle(.restore(items: items, alwaysAllow: false)).error else { return }
                popUp.show("It couldn’t be restored", error, buttons: [("OK", {})])
            }
        case Self.scan:
            if let kind { start(ScanRequest(kind: kind)) }
        case Self.scanDisk:
            if let path { start(ScanRequest(kind: .files, paths: [path], deep: true)) }
        case UNNotificationDefaultActionIdentifier:
            HelperDelegate.open(category == "moved" ? "dog-house" : category == "health" ? "mac-health"
                : category == "due" || category == "info" ? "home" : "results")
        default:
            break
        }
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let action = response.actionIdentifier
        let category = content.categoryIdentifier
        let items = (content.userInfo["items"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
        let kind = (content.userInfo["kind"] as? String).flatMap(ScanKind.init(rawValue:))
        let path = content.userInfo["path"] as? String
        await MainActor.run { self.chose(action, category: category, items: items, kind: kind, path: path) }
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter,
                                            willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
