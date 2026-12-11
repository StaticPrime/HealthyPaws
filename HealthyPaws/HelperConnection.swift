import Foundation
import HealthyPawsKit
import PawsWire

/// The window's line to HealthyPaws Helper. The Helper is checked by its code signature before anything it says is
/// taken.
@MainActor
final class HelperConnection {
    private var connection: NSXPCConnection?
    var onSnapshot: (HelperSnapshot) -> Void = { _ in }
    /// Told when the Helper goes away.
    var onLost: () -> Void = {}

    /// Sends a request, and gives back the Helper's answer; nil if it couldn't be reached.
    func send(_ command: HelperCommand) async -> HelperReply? {
        let connection = open()
        let data = Wire.encode(command)
        let answer: Data? = await withCheckedContinuation { continuation in
            // XPC calls one of the two, once.
            let proxy = connection.remoteObjectProxyWithErrorHandler { @Sendable _ in continuation.resume(returning: nil) }
            guard let helper = proxy as? HelperService else { return continuation.resume(returning: nil) }
            helper.perform(data) { continuation.resume(returning: $0) }
        }
        return answer.flatMap { Wire.decode(HelperReply.self, from: $0) }
    }

    private func open() -> NSXPCConnection {
        if let connection { return connection }
        let new = NSXPCConnection(machServiceName: HelperNames.machService)
        new.setCodeSigningRequirement(HelperNames.requirement(identifier: PawsIdentifiers.helper))
        new.remoteObjectInterface = NSXPCInterface(with: HelperService.self)
        new.exportedInterface = NSXPCInterface(with: HelperClient.self)
        new.exportedObject = Receiver { @Sendable [weak self] data in
            guard let snapshot = Wire.decode(HelperSnapshot.self, from: data) else { return }
            Task { @MainActor in self?.onSnapshot(snapshot) }
        }
        new.interruptionHandler = { @Sendable [weak self] in Task { @MainActor in self?.lost() } }
        new.invalidationHandler = { @Sendable [weak self] in Task { @MainActor in self?.lost() } }
        new.resume()
        connection = new
        return new
    }

    private func lost() {
        guard let old = connection else { return }
        connection = nil
        old.invalidationHandler = nil
        old.invalidate()
        onLost()
    }

    private nonisolated final class Receiver: NSObject, HelperClient {
        private let take: @Sendable (Data) -> Void

        init(_ take: @escaping @Sendable (Data) -> Void) { self.take = take }

        func changed(_ snapshot: Data) { take(snapshot) }
    }
}
