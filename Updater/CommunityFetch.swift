// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import os
import PawsWire

/// Fetches the community rules, each source once a day at most. One that can't be reached, or answers with something
/// else, leaves what was fetched before in place.
enum CommunityFetch {
    private static let largest = 100 << 20

    static func run(log: Logger) {
        guard let folder = PawsIdentifiers.rulesFolder() else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for source in CommunityRules.Source.allCases {
            let kept = CommunityRules.record(of: source, in: folder)
            if let kept, abs(Date().timeIntervalSince(kept.fetched)) < CommunityRules.every { continue }
            autoreleasepool {
                do {
                    let (status, data, tag) = try download(source.url, unless: kept?.tag)
                    switch status {
                    case 200:
                        let contents = try CommunityRules.contents(of: data, from: source)
                        try CommunityRules.save(contents, from: source, tag: tag, in: folder)
                    case 304: try CommunityRules.keep(source, in: folder)
                    default: log.error("\(source.rawValue, privacy: .public): the server answered \(status)")
                    }
                } catch {
                    log.error("\(source.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private final class Answer: @unchecked Sendable {
        var result: Result<(Int, Data, String?), Error> = .failure(URLError(.unknown))
    }

    /// The download is kept in memory: on disk, a file of rules looks like what its rules describe.
    private static func download(_ url: URL, unless tag: String?) throws -> (Int, Data, String?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 180
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("HealthyPaws", forHTTPHeaderField: "User-Agent")
        if let tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, error in
            defer { done.signal() }
            if let error { return answer.result = .failure(error) }
            guard let response = response as? HTTPURLResponse, let data, data.count <= largest else {
                return answer.result = .failure(URLError(.badServerResponse))
            }
            answer.result = .success((response.statusCode, data, response.value(forHTTPHeaderField: "ETag")))
        }.resume()
        done.wait()
        return try answer.result.get()
    }
}
