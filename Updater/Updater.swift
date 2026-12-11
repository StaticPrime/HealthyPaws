// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import dnssd
import Foundation
import os
import PawsWire

/// Gets ClamAV's databases from Cisco, and, for whoever turns them on, the community rules from their authors. It's sandboxed to the network and
/// the definitions' folder: it downloads into a copy, checks the copy loads, and swaps it in all at once.
final class Updater: NSObject, UpdaterService, @unchecked Sendable {
    private let queue = DispatchQueue(label: "update", qos: .utility)
    private let log = Logger(subsystem: PawsIdentifiers.updater, category: "Updater")
    private static let databases = ["daily", "main", "bytecode"]

    func update(community: Bool, reply: @escaping @Sendable (Data) -> Void) {
        queue.async { [self] in
            let answer = update(community: community)
            // The rules come after, whatever became of the definitions: they're from other places.
            if community { CommunityFetch.run(log: log) }
            log.info("Update: \(answer.outcome.rawValue, privacy: .public) \(answer.message ?? "", privacy: .public)")
            reply(Wire.encode(answer))
        }
    }

    func communityRules(reply: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            CommunityFetch.run(log: log)
            reply()
        }
    }

    private func update(community: Bool) -> UpdateReply {
        guard let current = PawsIdentifiers.definitionsFolder() else {
            return UpdateReply(.failed, message: "The updater couldn’t find the definitions’ folder.")
        }
        let staging = current.deletingLastPathComponent().appendingPathComponent("Definitions.new", isDirectory: true)
        let files = FileManager.default
        try? files.removeItem(at: staging)
        defer { try? files.removeItem(at: staging) }
        do {
            // The copy starts from what's there, so only the changes are downloaded. On APFS it takes no space.
            if files.fileExists(atPath: current.path) {
                try files.copyItem(at: current, to: staging)
            } else {
                try files.createDirectory(at: staging, withIntermediateDirectories: true)
            }
        } catch {
            return UpdateReply(.failed, message: "The definitions couldn’t be copied: \(error.localizedDescription)")
        }

        let (status, updated) = download(into: staging.path)
        let existing = DefinitionLoader.versions(in: current.path)
        switch status {
        case FC_SUCCESS, FC_UPTODATE: break
        case FC_EFORBIDDEN, FC_ERETRYLATER:
            keepState(from: staging, to: current)
            return UpdateReply(.slowDown, message: String(cString: fc_strerror(status)), versions: existing)
        default:
            return UpdateReply(.failed, message: String(cString: fc_strerror(status)), versions: existing)
        }
        if updated == 0, let existing {
            keepState(from: staging, to: current)
            return UpdateReply(.upToDate, versions: existing)
        }

        // Only what loads is swapped in. The Mac set is enough to prove it, and takes a third of the memory of all.
        guard let versions = DefinitionLoader.versions(in: staging.path) else {
            return UpdateReply(.failed, message: "The download is incomplete.", versions: existing)
        }
        let loader = DefinitionLoader(keep: [.mac], community: community)
        do {
            let (engine, _) = try loader.engine(from: staging.path)
            cl_engine_free(engine)
        } catch {
            return UpdateReply(.failed, message: "The new definitions didn’t load: \(error.localizedDescription)",
                               versions: existing)
        }
        let swapped = files.fileExists(atPath: current.path)
            ? renamex_np(staging.path, current.path, UInt32(RENAME_SWAP)) == 0
            : rename(staging.path, current.path) == 0
        guard swapped else {
            return UpdateReply(.failed, message: "The new definitions couldn’t be put in place.", versions: existing)
        }
        return UpdateReply(.updated, summary: loader.summary(versions: versions), versions: versions)
    }

    /// freshclam's own record (who it is, and when it may next ask) is kept even when nothing else is.
    private func keepState(from staging: URL, to current: URL) {
        let name = "freshclam.dat"
        let new = staging.appendingPathComponent(name), old = current.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: new.path),
              FileManager.default.fileExists(atPath: current.path) else { return }
        _ = rename(new.path, old.path)
    }

    private func download(into folder: String) -> (status: fc_error_t, updated: UInt32) {
        let certificates = DefinitionLoader.certificates()
        setenv("CVD_CERTS_DIR", certificates, 1)
        var updated: UInt32 = 0
        let status = folder.withCString { database in
            NSTemporaryDirectory().withCString { temporary in
                certificates.withCString { certificates -> fc_error_t in
                    var config = fc_config()
                    config.maxAttempts = 3
                    config.connectTimeout = 30
                    config.requestTimeout = 60
                    config.databaseDirectory = database
                    config.tempDirectory = temporary
                    config.certsDirectory = certificates
                    let ready = fc_initialize(&config)
                    guard ready == FC_SUCCESS else { return ready }
                    defer { fc_cleanup() }
                    // Cisco publishes the current versions in a DNS record, so an up-to-date Mac asks for no files.
                    let record = Self.versionRecord("current.cvd.clamav.net").map { strdup($0) } ?? nil
                    var names: [UnsafeMutablePointer<CChar>?] = Self.databases.map { strdup($0) }
                    var servers: [UnsafeMutablePointer<CChar>?] = [strdup("https://database.clamav.net")]
                    defer {
                        free(record)
                        names.forEach { free($0) }
                        servers.forEach { free($0) }
                    }
                    return fc_update_databases(&names, UInt32(names.count), &servers, 1, 0, record, 1, nil, &updated)
                }
            }
        }
        return (status, updated)
    }

    /// The DNS TXT record with the current versions, asked through macOS's resolver: ClamAV's own lookup sends the query
    /// straight to the network's DNS server, which a sandboxed program may not reach.
    private static func versionRecord(_ name: String, timeout: Int32 = 10) -> String? {
        final class Answer { var text: String? }
        let answer = Answer()
        var service: DNSServiceRef?
        let error = DNSServiceQueryRecord(&service, DNSServiceFlags(kDNSServiceFlagsTimeout), 0, name,
                                          UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN),
                                          { _, _, _, error, _, _, _, length, data, _, context in
            guard error == kDNSServiceErr_NoError, length > 1, let data, let context else { return }
            let bytes = UnsafeRawBufferPointer(start: data, count: Int(length))
            let first = Int(bytes[0])                                  // a TXT record is length-prefixed strings
            guard first < bytes.count else { return }
            Unmanaged<Answer>.fromOpaque(context).takeUnretainedValue().text =
                String(decoding: bytes[1...first], as: UTF8.self)
        }, Unmanaged.passUnretained(answer).toOpaque())
        guard error == kDNSServiceErr_NoError, let service else { return nil }
        defer { DNSServiceRefDeallocate(service) }
        var descriptor = pollfd(fd: DNSServiceRefSockFD(service), events: Int16(POLLIN), revents: 0)
        if poll(&descriptor, 1, timeout * 1000) > 0 { DNSServiceProcessResult(service) }
        return answer.text
    }
}

@main
enum Main {
    static func main() {
        let delegate = ServiceListener(Updater(), UpdaterService.self)
        let listener = NSXPCListener.service()
        listener.delegate = delegate
        withExtendedLifetime(delegate) { listener.resume() }
    }
}
