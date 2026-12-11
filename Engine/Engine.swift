import Foundation
import HealthyPawsKit
import PawsWire
import os

/// The rule engine: Apple's malware rules and the community's, run by YARA-X's interpreter. It's sandboxed with no
/// files and no network: the rules come to it as text, and the files already open.
final class Engine: NSObject, EngineService, @unchecked Sendable {
    /// What one rule matched in the scan under way.
    private final class Matches {
        var found: [EngineScanReply.Match] = []
    }

    private final class Scanner {
        let pointer: OpaquePointer
        let matches = Matches()
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { yrx_scanner_destroy(pointer) }
    }

    /// The compiled rules, and the scanners made for them, one for each scan at a time. They go together, once the last
    /// scan using them is done.
    private final class RuleSet: @unchecked Sendable {
        let rules: OpaquePointer
        let idle = OSAllocatedUnfairLock<[Scanner]>(uncheckedState: [])
        init(_ rules: OpaquePointer) { self.rules = rules }
        deinit {
            // A scanner must go before the rules it uses.
            idle.withLockUnchecked { $0.removeAll() }
            yrx_rules_destroy(rules)
        }
    }

    private let current = OSAllocatedUnfairLock<RuleSet?>(uncheckedState: nil)
    private let scanning = DispatchQueue(label: "scan", qos: .utility, attributes: .concurrent)

    func compile(_ sources: Data, reply: @escaping @Sendable (Data) -> Void) {
        var compiler: OpaquePointer?
        guard let sources = Wire.decode([String: [String]].self, from: sources),
              yrx_compiler_create(UInt32(YRX_RELAXED_RE_SYNTAX), &compiler) == YRX_SUCCESS, let compiler else {
            return reply(Wire.encode(EngineCompileReply(error: "The rule compiler couldn’t start.")))
        }
        defer { yrx_compiler_destroy(compiler) }
        var failed = 0
        var failures: [String] = []
        // Each file has its own namespace: rules from different places may share a name.
        for (space, chunks) in sources.sorted(by: { $0.key < $1.key }) {
            let opened = yrx_compiler_new_namespace(compiler, space) == YRX_SUCCESS
            for source in chunks where !opened || yrx_compiler_add_source_with_origin(compiler, source, space) != YRX_SUCCESS {
                failed += 1
                if failures.count < 5 {
                    failures.append("\(space): \(yrx_last_error().map { String(cString: $0).prefix(200) } ?? "didn’t compile")")
                }
            }
        }
        guard let rules = yrx_compiler_build(compiler) else {
            return reply(Wire.encode(EngineCompileReply(error: "The rules didn’t compile.")))
        }
        let count = Int(yrx_rules_count(rules))
        var community = 0
        _ = withUnsafeMutablePointer(to: &community) { community in
            yrx_rules_iter(rules, { rule, context in
                guard let rule, let context, Engine.space(of: rule).hasPrefix(CommunityRules.space) else { return }
                context.assumingMemoryBound(to: Int.self).pointee += 1
            }, community)
        }
        let set = RuleSet(rules)
        current.withLockUnchecked { $0 = count > 0 ? set : nil }
        let error = failed == 0 ? nil : "\(failed) didn’t compile, among them:\n" + failures.joined(separator: "\n")
        reply(Wire.encode(EngineCompileReply(rules: count, community: community, error: error)))
    }

    private static func space(of rule: OpaquePointer) -> String {
        var space: UnsafePointer<UInt8>?
        var length = 0
        guard yrx_rule_namespace(rule, &space, &length) == YRX_SUCCESS, let space else { return "" }
        return String(decoding: UnsafeBufferPointer(start: space, count: length), as: UTF8.self)
    }

    private struct SendableHandle: @unchecked Sendable {
        let file: FileHandle
        init(_ file: FileHandle) { self.file = file }
    }

    func scan(_ file: FileHandle, reply: @escaping @Sendable (Data) -> Void) {
        let handle = SendableHandle(file)
        scanning.async { [self] in reply(Wire.encode(scan(handle.file.fileDescriptor))) }
    }

    private func scanner(for set: RuleSet) -> Scanner? {
        if let scanner = set.idle.withLockUnchecked({ $0.popLast() }) { return scanner }
        var pointer: OpaquePointer?
        guard yrx_scanner_create(set.rules, &pointer) == YRX_SUCCESS, let pointer else { return nil }
        let scanner = Scanner(pointer)
        _ = yrx_scanner_set_timeout(pointer, 60)
        _ = yrx_scanner_on_matching_rule(pointer, { rule, context in
            guard let rule, let context else { return }
            var identifier: UnsafePointer<UInt8>?
            var length = 0
            guard yrx_rule_identifier(rule, &identifier, &length) == YRX_SUCCESS, let identifier else { return }
            var match = EngineScanReply.Match(
                rule: String(decoding: UnsafeBufferPointer(start: identifier, count: length), as: UTF8.self),
                space: Engine.space(of: rule))
            _ = withUnsafeMutablePointer(to: &match) { match in
                yrx_rule_iter_metadata(rule, { metadata, context in
                    guard let metadata, let context, metadata.pointee.value_type == YRX_STRING,
                          let text = metadata.pointee.value.string else { return }
                    let match = context.assumingMemoryBound(to: EngineScanReply.Match.self)
                    switch String(cString: metadata.pointee.identifier) {
                    case "description": match.pointee.description = String(cString: text)
                    case "author": match.pointee.author = String(cString: text)
                    case "threat_name": match.pointee.title = String(cString: text)
                    default: break
                    }
                }, match)
            }
            Unmanaged<Matches>.fromOpaque(context).takeUnretainedValue().found.append(match)
        }, Unmanaged.passUnretained(scanner.matches).toOpaque())
        return scanner
    }

    private func scan(_ descriptor: Int32) -> EngineScanReply {
        guard let set = current.withLockUnchecked({ $0 }) else { return EngineScanReply(error: "No rules are loaded.") }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size > 0 else { return EngineScanReply() }
        let size = Int(info.st_size)
        guard let bytes = mmap(nil, size, PROT_READ, MAP_PRIVATE, descriptor, 0), bytes != MAP_FAILED else {
            return EngineScanReply(error: "The file couldn’t be read.")
        }
        defer { munmap(bytes, size) }
        guard let scanner = scanner(for: set) else { return EngineScanReply(error: "The rule scanner couldn’t start.") }
        scanner.matches.found = []
        let result = yrx_scanner_scan(scanner.pointer, bytes.assumingMemoryBound(to: UInt8.self), size)
        // A community rule for another platform's files says nothing about this one, and a few say nothing at all.
        let head = Array(UnsafeRawBufferPointer(start: bytes, count: min(size, 8)))
        let types = CommunityRules.types(forFileStarting: head)
        let matches = scanner.matches.found.filter { match in
            guard match.isCommunity, let space = match.space else { return true }
            return CommunityRules.mayReport(match.rule, space: space, onFilesOf: types)
        }
        set.idle.withLockUnchecked { $0.append(scanner) }
        guard result == YRX_SUCCESS else { return EngineScanReply(error: "The rules couldn’t check the file.") }
        return EngineScanReply(matches: matches)
    }
}

/// Hands the engine to the Helper that opens it.
final class ServiceListener: NSObject, NSXPCListenerDelegate {
    private let engine = Engine()
    /// How many connections the Helper holds.
    private let held = OSAllocatedUnfairLock(initialState: 0)

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: EngineService.self)
        connection.exportedObject = engine
        // Gone soon after the Helper lets go, so its memory goes back to the Mac. Not if it has come back in the meantime:
        // leaving then would cut off what it has just asked for.
        held.withLock { $0 += 1 }
        connection.invalidationHandler = { [held] in
            held.withLock { $0 -= 1 }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if held.withLock({ $0 == 0 }) { exit(0) }
            }
        }
        connection.resume()
        return true
    }
}

@main
enum Main {
    static func main() {
        let delegate = ServiceListener()
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        withExtendedLifetime(delegate) { listener.resume() }
    }
}
