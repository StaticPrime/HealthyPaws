// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import dnssd

/// ClamAV's current versions from its DNS TXT record, asked through macOS's resolver. ClamAV's own lookup sends the
/// query straight to the network's DNS server, which a sandboxed program may not reach.
func definitionVersions(_ name: String, timeout: Int32 = 10) -> String? {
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

final class Updater: NSObject, UpdaterService {
    func update(reply: @escaping (String) -> Void) {
        let start = Date()
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup),
              let certs = Bundle.main.resourcePath else { return reply("no app group or certificates") }
        let definitions = group.appendingPathComponent("Definitions").path
        let temporary = NSTemporaryDirectory()
        var config = fc_config()
        config.maxAttempts = 3
        config.connectTimeout = 30
        config.requestTimeout = 60
        let error: String? = definitions.withCString { database in
            temporary.withCString { temp in
                certs.withCString { certificates in
                    config.databaseDirectory = database
                    config.tempDirectory = temp
                    config.certsDirectory = certificates
                    setenv("CVD_CERTS_DIR", certs, 1)
                    var status = fc_initialize(&config)
                    guard status == FC_SUCCESS else { return "init: \(String(cString: fc_strerror(status)))" }
                    defer { fc_cleanup() }
                    let dns = definitionVersions("current.cvd.clamav.net") ?? "none"
                    let info = dns == "none" ? nil : strdup(dns)
                    defer { free(info) }
                    var names: [UnsafeMutablePointer<CChar>?] = ["daily", "main", "bytecode"].map { (name: String) in strdup(name) }
                    var servers = [strdup("https://database.clamav.net")]
                    var updated: UInt32 = 0
                    status = fc_update_databases(&names, UInt32(names.count), &servers, 1, 0, info, 1, nil, &updated)
                    names.forEach { free($0) }; servers.forEach { free($0) }
                    return status == FC_SUCCESS || status == FC_UPTODATE
                        ? "ok, \(updated) updated; DNS info: \(dns.prefix(60))"
                        : "update: \(String(cString: fc_strerror(status)))"
                }
            }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: definitions))?.sorted().joined(separator: " ") ?? ""
        reply("\(error ?? "?") in \(String(format: "%.1f", -start.timeIntervalSinceNow)) s [\(files)]")
    }

    func probe(path: String, reply: @escaping (String) -> Void) { reply(sandboxProbe(path)) }
}

@main struct Main { static func main() { serve(Updater(), UpdaterService.self) } }
