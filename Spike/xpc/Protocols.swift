// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
// What the host asks of each service. Only open files and plain text cross over, as LICENSING.md requires.
import Foundation

@objc(HPScannerService) protocol ScannerService {
    func load(types: String, reply: @escaping (String) -> Void)
    func scan(_ file: FileHandle, reply: @escaping (String) -> Void)
    func probe(path: String, reply: @escaping (String) -> Void)
}

@objc(HPEngineService) protocol EngineService {
    func compile(_ rules: [String: String], reply: @escaping (String) -> Void)
    func scan(_ file: FileHandle, reply: @escaping (String) -> Void)
    func probe(path: String, reply: @escaping (String) -> Void)
}

@objc(HPUpdaterService) protocol UpdaterService {
    func update(reply: @escaping (String) -> Void)
    func probe(path: String, reply: @escaping (String) -> Void)
}

let appGroup = "PNQZ3UU9R9.com.pugglesoft.HealthyPaws"
let serviceBase = "com.pugglesoft.HealthyPaws.spike."
