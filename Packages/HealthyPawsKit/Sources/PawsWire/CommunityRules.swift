// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// Malware rules and lists that security researchers publish, fetched once a day beside Cisco's definitions. Each rule
/// is sorted by the platform it's about, so that a scan loads only the types it checks for. They're newer and less
/// tried than Apple's rules and Cisco's definitions, so what they find is reported, never moved by itself.
///
/// None of them is part of HealthyPaws: each Mac downloads them from their authors, under their own licences.
public enum CommunityRules {
    public enum Source: String, CaseIterable, Codable, Sendable {
        /// Elastic's rules, under the Elastic License 2.0.
        case elastic
        /// YARA Forge's core set, drawn from many researchers' rules, each under its own licence.
        case forge
        /// Echap's list of stalkerware apps for Android, by the fingerprint of each file, under CC BY 4.0.
        case stalkerware

        public var url: URL {
            let address = switch self {
            case .elastic: "https://codeload.github.com/elastic/protections-artifacts/zip/refs/heads/main"
            case .forge: "https://github.com/YARAHQ/yara-forge/releases/latest/download/yara-forge-rules-core.zip"
            case .stalkerware: "https://codeload.github.com/AssoEchap/stalkerware-indicators/zip/refs/heads/master"
            }
            return URL(string: address)!
        }
    }

    /// What every community rule's namespace starts with, which is how a match is told from one of Apple's.
    public static let space = "community/"

    /// One rule, or the rules of one file, with the namespace it's compiled in.
    public struct Rule: Codable, Sendable, Equatable {
        public var space: String
        public var type: SignatureType
        public var text: String

        public init(space: String, type: SignatureType, text: String) {
            self.space = space
            self.type = type
            self.text = text
        }
    }

    /// What one source's download holds.
    public struct Contents: Sendable, Equatable {
        public var rules: [Rule] = []
        /// File fingerprints in ClamAV's format, for the list that is one.
        public var hashes: [String] = []
        public var isEmpty: Bool { rules.isEmpty && hashes.isEmpty }
    }

    // MARK: Reading a download

    public static func contents(of archive: Data, from source: Source) throws -> Contents {
        let zip = try ZipArchive(archive)
        var contents = Contents()
        for entry in zip.entries.sorted(by: { $0.name < $1.name }) {
            let parts = entry.name.split(separator: "/")
            let file = parts.last.map(String.init) ?? ""
            switch source {
            case .elastic:
                guard file.hasSuffix(".yar"), parts.dropLast().suffix(2).elementsEqual(["yara", "rules"]) else { continue }
                contents.rules.append(Rule(space: space + "elastic/" + file, type: type(ofElasticFile: file),
                                           text: try zip.text(of: entry)))
            case .forge:
                guard file.hasSuffix(".yar") else { continue }
                contents.rules += split(try zip.text(of: entry), space: space + "forge")
            case .stalkerware:
                guard file == "samples.csv" else { continue }
                contents.hashes += hashes(inSamples: try zip.text(of: entry))
            }
        }
        return contents
    }

    /// What each line of a rule gives `key`, in quotes.
    private static func values(of key: String, in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(key), line.dropFirst(key.count).drop(while: \.isWhitespace).first == "=",
                  let open = line.firstIndex(of: "\""), let close = line.lastIndex(of: "\""), open < close else { return nil }
            return String(line[line.index(after: open) ..< close])
        }
    }

    /// The name of the rule a line starts, if it starts one.
    private static func ruleName(starting line: Substring) -> (name: String, isPrivate: Bool)? {
        var words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "{" || $0 == ":" || $0 == "\r" })[...]
        var isPrivate = false
        while let word = words.first, word == "private" || word == "global" {
            isPrivate = isPrivate || word == "private"
            words.removeFirst()
        }
        guard words.first == "rule", words.count > 1, line.first?.isWhitespace == false else { return nil }
        return (String(words[words.startIndex + 1]), isPrivate)
    }

    /// How many rules a text reports with: the private ones only help others.
    static func count(in text: String) -> Int {
        text.split(separator: "\n").count { ruleName(starting: $0)?.isPrivate == false }
    }

    /// One file of many rules, taken apart so that a rule that doesn't compile costs only itself, and each can go with
    /// its own platform. The private ones, which others lean on, go with every platform, in their place.
    static func split(_ text: String, space: String) -> [Rule] {
        var imports: [Substring] = []
        var chunks: [(name: String, isPrivate: Bool, lines: [Substring])] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let rule = ruleName(starting: line) {
                chunks.append((rule.name, rule.isPrivate, [line]))
            } else if line.hasPrefix("import ") {
                imports.append(line)
            } else if !chunks.isEmpty {
                chunks[chunks.count - 1].lines.append(line)
            }
        }
        let sorted = chunks.map { chunk in
            let body = chunk.lines.joined(separator: "\n")
            // Only the imports the rule uses, so a module the engine lacks costs only the rules that need it.
            let head = imports.filter { line in
                line.split(separator: "\"").dropFirst().first.map { body.contains($0 + ".") } ?? false
            }
            return (isPrivate: chunk.isPrivate, type: chunk.isPrivate ? nil : type(ofRules: [chunk.name], text: body),
                    text: head.map { $0 + "\n" }.joined() + body)
        }
        let types = Set(sorted.compactMap(\.type))
        return sorted.flatMap { rule in
            (rule.type.map { [$0] } ?? types.sorted()).map { Rule(space: space, type: $0, text: rule.text) }
        }
    }

    // MARK: Sorting by platform

    /// Elastic's files are named for the platform. Rules for several are checked as Mac threats are: always.
    static func type(ofElasticFile name: String) -> SignatureType {
        switch name.prefix(while: { $0 != "_" }).lowercased() {
        case "macos", "multi": .mac
        case "windows": .windows
        case "linux": .linux
        default: .other
        }
    }

    private static func words(_ text: some StringProtocol) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    /// The platform a rule is about, from its name first, then what it says it finds, then the kind of file it looks
    /// for. Most unmarked rules are about Windows.
    public static func type(ofRules names: [String], text: String) -> SignatureType {
        let name = names.reduce(into: Set<String>()) { $0.formUnion(words($1)) }
        let said = words(values(of: "description", in: text).joined(separator: " "))
        let mac: Set = ["mac", "macos", "osx", "macho", "darwin", "amos"]
        func isMac(_ words: Set<String>) -> Bool { !words.isDisjoint(with: mac) || words.contains { $0.hasPrefix("macos") } }
        func has(_ words: Set<String>, _ any: Set<String>) -> Bool { !words.isDisjoint(with: any) }
        if has(name, ["java", "jar"]) { return .web }
        if isMac(name) { return .mac }
        if has(name, ["win", "win32", "win64", "windows", "pe", "exe", "dll", "dotnet", "msil", "lnk", "powershell", "ps1",
                      "vbs"]) { return .windows }
        if has(name, ["android", "andr", "apk", "dex", "ios", "iphone"]) { return .mobile }
        if has(name, ["linux", "lin", "elf", "unix"]) { return .linux }
        if has(name, ["php", "webshell", "webshl", "asp", "aspx", "jsp", "javascript", "js", "html"]) { return .web }
        if has(name, ["doc", "docx", "docm", "xls", "xlsx", "xlsm", "pdf", "rtf", "maldoc", "office", "ole", "onenote",
                      "macro", "vba", "excel"]) { return .documents }
        if has(name, ["email", "eml"]) { return .email }
        if isMac(said.subtracting(["mac"])) { return .mac }
        if has(said, ["android"]) { return .mobile }
        if has(said, ["linux"]) { return .linux }
        let code = text.lowercased()
        func looksFor(_ magic: [String]) -> Bool { magic.contains { code.contains($0) } }
        let windows = looksFor(["0x5a4d", "pe.is_pe", "pe.imports", "pe.number_of_sections"])
        if !windows {
            if looksFor(["0xfeedfacf", "0xcffaedfe", "0xfeedface", "0xcefaedfe", "macho."]) { return .mac }
            if looksFor(["0x464c457f", "0x7f454c46", "7f 45 4c 46", "elf."]) { return .linux }
        }
        return .windows
    }

    // MARK: Which files a rule is for

    /// The types whose rules can say something about a file that starts like this; nil when any can. A rule for another
    /// platform that matches a program is a false alarm: rules for Windows and Java would flag many Mac programs.
    public static func types(forFileStarting head: [UInt8]) -> Set<SignatureType>? {
        guard head.count >= 8 else { return nil }
        switch Array(head[0 ..< 4]) {
        case [0xfe, 0xed, 0xfa, 0xce], [0xfe, 0xed, 0xfa, 0xcf], [0xce, 0xfa, 0xed, 0xfe], [0xcf, 0xfa, 0xed, 0xfe],
             [0xbe, 0xba, 0xfe, 0xca]:
            return [.mac]
        case [0xca, 0xfe, 0xba, 0xbe]:
            // A universal program says how many it holds, a few; a Java class says its version, 45 or more.
            return head[4] == 0 && head[5] == 0 && head[6] == 0 && head[7] < 40 ? [.mac] : [.web]
        case [0x7f, 0x45, 0x4c, 0x46]: return [.linux, .mac]
        case [0x64, 0x65, 0x78, 0x0a]: return [.mobile]
        // The Mac's rules include those for every platform.
        default: return head[0] == 0x4d && head[1] == 0x5a ? [.windows, .mac] : nil
        }
    }

    /// Rules that flag ordinary files: each looks for something plenty of good ones have.
    private static let noisy: Set = [
        // Wallet add-ons' IDs, which a browser lists too.
        "Macos_Infostealer_Wallets_8e469ea0",
        // What popular web libraries do to make a PDF or load WebAssembly.
        "ELCEEF_HTML_Smuggling_A", "DELIVRTO_SUSP_HTML_WASM_Smuggling",
    ]

    /// Whether a community rule's match is worth reporting. It's asked of each match, not of the download, so that one
    /// bad rule can be left out of a file of good ones, and from the first start of the app that knows it's bad.
    public static func mayReport(_ rule: String, space: String, onFilesOf types: Set<SignatureType>?) -> Bool {
        if noisy.contains(rule) { return false }
        guard let types, let type = type(ofSpace: space) else { return true }
        return types.contains(type)
    }

    /// The type of a community rule's namespace, as `load` names them.
    public static func type(ofSpace space: String) -> SignatureType? {
        let parts = space.split(separator: "/")
        return parts.count > 1 ? SignatureType(rawValue: String(parts[1])) : nil
    }

    // MARK: Fingerprints

    /// ClamAV's line for each sample: reported as unwanted, so never moved by itself.
    static func hashes(inSamples text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).dropFirst().compactMap { line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 5, fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit) else { return nil }
            let app = String(fields[4].map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
            // Any size, which ClamAV allows from its feature level 73.
            return "\(fields[0].lowercased()):*:PUA.Andr.Spyware.\(app.isEmpty ? "Stalkerware" : app):73"
        }
    }
}
