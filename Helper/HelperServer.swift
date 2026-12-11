import Foundation
import HealthyPawsKit
import os
import PawsWire

/// Listens for HealthyPaws' window, and tells every window watching how things change. Only HealthyPaws' own app, signed
/// by the same team, gets through.
@MainActor
final class HelperServer: NSObject, NSXPCListenerDelegate {
    private let core: HelperCore
    private let listener = NSXPCListener(machServiceName: HelperNames.machService)
    private var watchers: [ObjectIdentifier: NSXPCConnection] = [:]
    private var connections: Set<ObjectIdentifier> = []
    private var pushing = false
    /// Told when a window comes or goes.
    var onClientsChanged: () -> Void = {}
    /// Told each time a window connects, which it does as HealthyPaws is opened.
    var onWindowOpened: () -> Void = {}

    var clientCount: Int { connections.count }

    init(core: HelperCore) {
        self.core = core
        super.init()
    }

    func start() {
        listener.setConnectionCodeSigningRequirement(HelperNames.requirement(identifier: PawsIdentifiers.app))
        listener.delegate = self
        listener.resume()
    }

    nonisolated func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: HelperService.self)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClient.self)
        nonisolated(unsafe) let accepted = connection
        connection.exportedObject = Session { [weak self] command in
            guard let self else { return HelperReply(error: "HealthyPaws Helper is closing.") }
            return await handle(command, from: accepted, id: id)
        }
        connection.invalidationHandler = { [weak self] in Task { @MainActor in self?.left(id) } }
        Task { @MainActor in
            connections.insert(id)
            onWindowOpened()
            onClientsChanged()
        }
        connection.resume()
        return true
    }

    private func handle(_ command: HelperCommand, from connection: NSXPCConnection, id: ObjectIdentifier) async -> HelperReply {
        connections.insert(id)
        if command == .watch { watchers[id] = connection }
        return await core.handle(command)
    }

    private func left(_ id: ObjectIdentifier) {
        watchers[id] = nil
        connections.remove(id)
        onClientsChanged()
    }

    /// Sends how things stand to every window watching, no more than ten times a second.
    func push() {
        guard !watchers.isEmpty, !pushing else { return }
        pushing = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self else { return }
            pushing = false
            let data = Wire.encode(core.snapshot)
            for connection in watchers.values { (connection.remoteObjectProxy as? HelperClient)?.changed(data) }
        }
    }

    /// One connection's end of the line.
    private nonisolated final class Session: NSObject, HelperService, @unchecked Sendable {
        private let handle: @MainActor (HelperCommand) async -> HelperReply

        init(_ handle: @escaping @MainActor (HelperCommand) async -> HelperReply) { self.handle = handle }

        func perform(_ command: Data, reply: @escaping @Sendable (Data) -> Void) {
            guard let command = Wire.decode(HelperCommand.self, from: command) else {
                return reply(Wire.encode(HelperReply(error: "HealthyPaws Helper didn’t understand that. Quit and reopen HealthyPaws.")))
            }
            Task { @MainActor [handle] in reply(Wire.encode(await handle(command))) }
        }
    }
}
