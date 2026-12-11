import Foundation
import HealthyPawsKit
import PawsWire
import PuggleLink

/// HealthyPaws Helper's line to GuardDog. A version of GuardDog that can be asked serves `PuggleLink.guardDog`. With any
/// other, and without GuardDog, every question goes unanswered at once.
nonisolated struct GuardDogClient: Sendable {
    func status() async -> GuardDogStatus? {
        await ask { $0.status(reply: $1) }
    }

    func networkSummary(_ path: String) async -> NetworkSummary? {
        let request = PuggleLink.encode(ProgramRequest(path: path))
        return await ask { $0.networkSummary(request, reply: $1) }
    }

    func watch(_ path: String, until: Date) async {
        let request = PuggleLink.encode(WatchRequest(path: path, until: until))
        let _: LinkAnswer? = await ask { $0.watch(request, reply: $1) }
    }

    /// Why GuardDog didn't cut the program off; nil when it did.
    func block(_ path: String, reason: String) async -> String? {
        let request = PuggleLink.encode(BlockRequest(path: path, reason: reason))
        let answer: LinkAnswer? = await ask { $0.block(request, reply: $1) }
        guard let answer else { return "GuardDog didn’t answer, so nothing was cut off." }
        return answer.error
    }

    /// One question, on a connection of its own: they're few and far between.
    private func ask<Reply: Decodable & Sendable>(
        _ message: (GuardDogLink, @escaping @Sendable (Data) -> Void) -> Void) async -> Reply? {
        let connection = NSXPCConnection(machServiceName: PuggleLink.guardDog)
        connection.setCodeSigningRequirement(PuggleLink.requirement(PuggleLink.guardDogServers, team: PawsIdentifiers.team))
        connection.remoteObjectInterface = NSXPCInterface(with: GuardDogLink.self)
        connection.resume()
        defer { connection.invalidate() }
        let data: Data? = await withCheckedContinuation { continuation in
            let first = Once(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { @Sendable _ in first.answer(nil) }
            guard let service = proxy as? GuardDogLink else { return first.answer(nil) }
            // One that's there and says nothing isn't waited for.
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { first.answer(nil) }
            message(service) { first.answer($0) }
        }
        return data.flatMap { PuggleLink.decode(Reply.self, from: $0) }
    }

    /// Takes the first answer, from GuardDog, from XPC or from the clock, and drops the rest.
    private nonisolated final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data?, Never>?

        init(_ continuation: CheckedContinuation<Data?, Never>) { self.continuation = continuation }

        func answer(_ data: Data?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: data)
        }
    }
}
