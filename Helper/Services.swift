import Foundation
import HealthyPawsKit
import os
import PawsWire

/// A connection to one of the services inside HealthyPaws Helper, made when first needed. Closing it lets the service
/// leave, and its memory with it. Every message with a reply is answered once: by the service, or with its failure.
nonisolated final class ServiceConnection: @unchecked Sendable {
    private let name: String
    private let interface: Protocol
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    /// Called when the service stopped or was let go, and so lost what it had loaded.
    var lost: @Sendable () -> Void = {}

    init(_ name: String, _ interface: Protocol) {
        self.name = name
        self.interface = interface
    }

    private func open() -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        if let connection { return connection }
        let new = NSXPCConnection(serviceName: name)
        new.remoteObjectInterface = NSXPCInterface(with: interface)
        new.interruptionHandler = { [weak self] in self?.lost() }
        new.invalidationHandler = { [weak self] in self?.lost() }
        new.resume()
        connection = new
        return new
    }

    func send<Service>(_: Service.Type, failure: @escaping @Sendable (String) -> Void, _ message: (Service) -> Void) {
        let proxy = open().remoteObjectProxyWithErrorHandler { failure($0.localizedDescription) }
        guard let service = proxy as? Service else { return failure("The service isn’t there.") }
        message(service)
    }

    func close() {
        lock.lock()
        let closing = connection
        connection = nil
        lock.unlock()
        closing?.invalidate()
    }
}

nonisolated final class ScannerClient: @unchecked Sendable {
    private let service = ServiceConnection(PawsIdentifiers.scanner, ScannerService.self)
    private let state = OSAllocatedUnfairLock(initialState: (types: [SignatureType](), isLoaded: false))

    init() {
        service.lost = { [state] in state.withLock { $0.isLoaded = false } }
    }

    func load(_ types: [SignatureType], reply: @escaping @Sendable (LoadReply) -> Void) {
        state.withLock { $0.types = types }
        service.send(ScannerService.self, failure: { reply(LoadReply(error: $0)) }) { scanner in
            scanner.load(Wire.encode(LoadRequest(types: types))) { [state] data in
                let answer = Wire.decode(LoadReply.self, from: data) ?? LoadReply(error: "The scanner’s answer wasn’t understood.")
                state.withLock { $0.isLoaded = answer.error == nil }
                reply(answer)
            }
        }
    }

    func scan(_ file: FileHandle, name: String, reply: @escaping @Sendable (ScanReply) -> Void) {
        let (types, isLoaded) = state.withLock { ($0.types, $0.isLoaded) }
        guard isLoaded else {
            // The scanner stopped part of the way through: it loads again, then goes on.
            let box = Handle(file)
            return load(types) { [self] answer in
                if let error = answer.error { return reply(ScanReply(.failed, error: error)) }
                send(box.file, name: name, reply: reply)
            }
        }
        send(file, name: name, reply: reply)
    }

    private func send(_ file: FileHandle, name: String, reply: @escaping @Sendable (ScanReply) -> Void) {
        service.send(ScannerService.self, failure: { reply(ScanReply(.failed, error: $0)) }) { scanner in
            scanner.scan(file, name: name) { data in
                reply(Wire.decode(ScanReply.self, from: data) ?? ScanReply(.failed, error: "No answer."))
            }
        }
    }

    func close() {
        state.withLock { $0.isLoaded = false }
        service.close()
    }
}

nonisolated final class EngineClient: @unchecked Sendable {
    private let service = ServiceConnection(PawsIdentifiers.engine, EngineService.self)
    private let state = OSAllocatedUnfairLock(initialState: (sources: [String: String](), isCompiled: false))

    init() {
        service.lost = { [state] in state.withLock { $0.isCompiled = false } }
    }

    var isCompiled: Bool { state.withLock { $0.isCompiled } }

    func compile(_ sources: [String: String], reply: @escaping @Sendable (EngineCompileReply) -> Void) {
        state.withLock { $0.sources = sources }
        service.send(EngineService.self, failure: { reply(EngineCompileReply(error: $0)) }) { engine in
            engine.compile(sources) { [state] data in
                let answer = Wire.decode(EngineCompileReply.self, from: data) ?? EngineCompileReply(error: "No answer.")
                state.withLock { $0.isCompiled = answer.rules > 0 }
                reply(answer)
            }
        }
    }

    func scan(_ file: FileHandle, reply: @escaping @Sendable (EngineScanReply) -> Void) {
        let (sources, isCompiled) = state.withLock { ($0.sources, $0.isCompiled) }
        // Without rules there's nothing to ask: the virus definitions still check the file.
        guard !sources.isEmpty else { return reply(EngineScanReply()) }
        guard isCompiled else {
            let box = Handle(file)
            return compile(sources) { [self] answer in
                if answer.rules == 0 { return reply(EngineScanReply(error: answer.error ?? "The rules didn’t compile.")) }
                send(box.file, reply: reply)
            }
        }
        send(file, reply: reply)
    }

    private func send(_ file: FileHandle, reply: @escaping @Sendable (EngineScanReply) -> Void) {
        service.send(EngineService.self, failure: { reply(EngineScanReply(error: $0)) }) { engine in
            engine.scan(file) { data in
                reply(Wire.decode(EngineScanReply.self, from: data) ?? EngineScanReply(error: "No answer."))
            }
        }
    }

    func close() {
        state.withLock { $0.isCompiled = false }
        service.close()
    }
}

nonisolated final class UpdaterClient: @unchecked Sendable {
    private let service = ServiceConnection(PawsIdentifiers.updater, UpdaterService.self)

    func update(reply: @escaping @Sendable (UpdateReply) -> Void) {
        service.send(UpdaterService.self, failure: { reply(UpdateReply(.failed, message: $0)) }) { updater in
            updater.update { [service] data in
                reply(Wire.decode(UpdateReply.self, from: data) ?? UpdateReply(.failed, message: "No answer."))
                service.close()
            }
        }
    }
}

/// An open file, passed from one thread to another.
nonisolated private struct Handle: @unchecked Sendable {
    let file: FileHandle
    init(_ file: FileHandle) { self.file = file }
}

/// The two engines as a scan uses them.
nonisolated struct Engines: FileChecker {
    let scanner: ScannerClient
    let engine: EngineClient

    func checkDefinitions(_ file: FileHandle, name: String, answer: @escaping @Sendable (ScanReply) -> Void) {
        scanner.scan(file, name: name, reply: answer)
    }

    func checkRules(_ file: FileHandle, answer: @escaping @Sendable (EngineScanReply) -> Void) {
        engine.scan(file, reply: answer)
    }
}
