import Foundation
import HealthyPawsKit
import PawsWire
import PuggleLink

/// HealthyPaws Link: listens for GuardDog, PMail, TidyPaws and the `healthypaws` command, each signed by the same team,
/// and no one else. What they ask is in `HelperCore+Link`.
@MainActor
final class LinkServer: NSObject, NSXPCListenerDelegate {
    private nonisolated let core: HelperCore
    private let listener = NSXPCListener(machServiceName: PuggleLink.healthyPaws)
    private var connections: Set<ObjectIdentifier> = []
    /// Told when a caller comes or goes.
    var onClientsChanged: () -> Void = {}

    var clientCount: Int { connections.count }

    init(core: HelperCore) {
        self.core = core
        super.init()
    }

    func start() {
        listener.setConnectionCodeSigningRequirement(
            PuggleLink.requirement(PuggleLink.healthyPawsCallers, team: PawsIdentifiers.team))
        listener.delegate = self
        listener.resume()
    }

    nonisolated func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: HealthyPawsLink.self)
        connection.exportedObject = Session(core)
        connection.invalidationHandler = { [weak self] in Task { @MainActor in self?.changed { $0.remove(id) } } }
        Task { @MainActor in changed { $0.insert(id) } }
        connection.resume()
        return true
    }

    private func changed(_ change: (inout Set<ObjectIdentifier>) -> Void) {
        change(&connections)
        onClientsChanged()
    }

    /// One connection's end of the line.
    private nonisolated final class Session: NSObject, HealthyPawsLink, Sendable {
        private let core: HelperCore

        init(_ core: HelperCore) { self.core = core }

        func status(reply: @escaping @Sendable (Data) -> Void) {
            Task { @MainActor [core] in reply(PuggleLink.encode(core.linkStatus)) }
        }

        func consent(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let request = PuggleLink.decode(ConsentRequest.self, from: request) else {
                return reply(PuggleLink.encode(LinkConsent()))
            }
            Task { @MainActor [core] in reply(PuggleLink.encode(core.linkConsent(request))) }
        }

        func scanFile(_ file: FileHandle, request: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let request = PuggleLink.decode(ScanFileRequest.self, from: request) else { return refuse(reply) }
            let passed = Passed(file)
            Task { @MainActor [core] in reply(PuggleLink.encode(await core.linkScan(passed.file, request))) }
        }

        func report(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let request = PuggleLink.decode(ReportRequest.self, from: request) else { return refuse(reply) }
            Task { @MainActor [core] in reply(PuggleLink.encode(await core.linkReport(request))) }
        }

        func moveToDogHouse(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let request = PuggleLink.decode(MoveRequest.self, from: request) else {
                return reply(PuggleLink.encode(LinkAnswer(error: Self.notUnderstood)))
            }
            Task { @MainActor [core] in reply(PuggleLink.encode(await core.linkMove(request.id))) }
        }

        func markSafe(_ file: FileHandle, request: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let request = PuggleLink.decode(MarkSafeRequest.self, from: request) else {
                return reply(PuggleLink.encode(LinkAnswer(error: Self.notUnderstood)))
            }
            let passed = Passed(file)
            Task { @MainActor [core] in reply(PuggleLink.encode(await core.linkMarkSafe(passed.file, request))) }
        }

        func quickScan(_ request: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let request = PuggleLink.decode(QuickScanRequest.self, from: request) else {
                return reply(PuggleLink.encode(LinkAnswer(error: Self.notUnderstood)))
            }
            Task { @MainActor [core] in reply(PuggleLink.encode(core.linkQuickScan(request))) }
        }

        private static let notUnderstood = "HealthyPaws didn’t understand that. Update HealthyPaws."

        private func refuse(_ reply: @Sendable (Data) -> Void) {
            reply(PuggleLink.encode(LinkVerdict(result: .failed, error: Self.notUnderstood)))
        }
    }

    /// An open file, passed from one thread to another.
    private nonisolated struct Passed: @unchecked Sendable {
        let file: FileHandle
        init(_ file: FileHandle) { self.file = file }
    }
}
