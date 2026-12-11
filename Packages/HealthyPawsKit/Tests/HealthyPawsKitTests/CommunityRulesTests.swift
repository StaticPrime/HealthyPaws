import Foundation
import HealthyPawsKit
@testable import PawsWire
import Testing

struct CommunityRulesTests {
    private typealias Rules = CommunityRules

    /// A zip made by the system's own tool, with harmless text in it.
    private func zip(_ files: [String: String]) throws -> Data {
        let folder = try TemporaryFolder()
        let contents = folder.url.appendingPathComponent("in")
        for (name, text) in files {
            let file = contents.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let archive = folder.url.appendingPathComponent("out.zip")
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        tool.currentDirectoryURL = contents
        tool.arguments = ["-q", "-r", archive.path, "."]
        try tool.run()
        tool.waitUntilExit()
        return try Data(contentsOf: archive)
    }

    @Test func readsAZipAndRefusesWhatIsNotOne() throws {
        let long = String(repeating: "paws and claws\n", count: 500)           // long enough to be deflated
        let archive = try ZipArchive(zip(["a/one.txt": long, "two.txt": "2"]))
        #expect(archive.entries.map(\.name).sorted() == ["a/one.txt", "two.txt"])
        #expect(try archive.text(of: #require(archive.entries.first { $0.name == "a/one.txt" })) == long)
        #expect(throws: (any Error).self) { try ZipArchive(Data("<html>Moved</html>".utf8)) }
    }

    @Test func sortsRulesByPlatform() {
        func type(_ name: String, _ text: String = "") -> SignatureType { Rules.type(ofRules: [name], text: text) }
        #expect(type("MAL_CRIME_DROPPER_MACOS_Sample") == .mac)
        #expect(type("Foxveil_AMOS_Script") == .mac)
        #expect(type("JAVA_Malware_AMOS_Thing") == .web)
        #expect(type("Win32_Stealer_Thing") == .windows)
        #expect(type("Hunt_LNK_Timestamps", "description = \"No MAC address\"") == .windows)
        #expect(type("Android_Spy_Thing") == .mobile)
        #expect(type("Linux_Miner_Thing") == .linux)
        #expect(type("Webshell_Thing") == .web)
        #expect(type("PDF_Lure") == .documents)
        #expect(type("Thing", "condition: uint32(0) == 0xfeedfacf") == .mac)
        #expect(type("Thing", "condition: uint32(0) == 0x464c457f") == .linux)
        #expect(type("Thing", "condition: uint16(0) == 0x5a4d or uint32(0) == 0xfeedfacf") == .windows)
        #expect(type("QuakBot") == .windows)
        // A MAC address is a network's.
        #expect(type("Thing", "description = \"Reads the MAC address\"") == .windows)
    }

    @Test func takesEachSourceForWhatItIs() throws {
        let rule = { (name: String, meta: String) in "rule \(name) {\n meta:\n  \(meta)\n condition:\n  false\n}\n" }
        let elastic = try Rules.contents(of: zip(["repo/yara/rules/MacOS_Trojan_A.yar": rule("a", "x = \"1\""),
                                                  "repo/yara/rules/Windows_Trojan_B.yar": rule("b", "x = \"1\""),
                                                  "repo/other/C.yar": rule("c", "x = \"1\"")]), from: .elastic)
        #expect(elastic.rules.map(\.type) == [.mac, .windows])
        #expect(elastic.rules.first?.space == "community/elastic/MacOS_Trojan_A.yar")

        let samples = "SHA256,Package Name,Certificate,Version,App\n" + String(repeating: "AB", count: 32)
            + ",com.example,00,1,Spy: App\nnot,a,hash,1,x\n"
        let list = try Rules.contents(of: zip(["repo/samples.csv": samples]), from: .stalkerware)
        #expect(list.hashes == [String(repeating: "ab", count: 32) + ":*:PUA.Andr.Spyware.Spy__App:73"])
    }

    @Test func takesApartOneFileOfManyRules() {
        let rules = Rules.split("""
            // A header.
            import "pe"
            private rule Shared { condition: true }
            rule Win_One { condition: Shared and pe.is_pe }
            rule Linux_Two
            {
                condition: false
            }
            """, space: "community/forge")
        // The private rule goes with each platform, ahead of what leans on it.
        #expect(rules.map(\.type) == [.windows, .linux, .windows, .linux])
        #expect(rules.allSatisfy { $0.space == "community/forge" })
        // A rule imports only what it uses.
        #expect(rules[2].text.hasPrefix("import \"pe\"\nrule Win_One") && !rules[2].text.contains("Linux_Two"))
        #expect(rules[3].text.hasPrefix("rule Linux_Two"))
    }

    @Test func keepsEachTypesRulesAndSaysWhenTheyChange() throws {
        let folder = try TemporaryFolder()
        var contents = Rules.Contents()
        contents.rules = [Rules.Rule(space: "community/elastic/a", type: .mac, text: "rule a { condition: false }"),
                          Rules.Rule(space: "community/elastic/b", type: .windows, text: "rule b { condition: false }")]
        try Rules.save(contents, from: .elastic, tag: "one", in: folder.url)
        var list = Rules.Contents()
        list.hashes = [String(repeating: "ab", count: 32) + ":*:PUA.Andr.Spyware.A:73"]
        try Rules.save(list, from: .stalkerware, tag: nil, in: folder.url)

        let first = Rules.summary(in: folder.url)
        #expect(first.counts == ["mac": 1, "windows": 1, "mobile": 1])
        #expect(Rules.load([.mac], from: folder.url) == ["community/mac/elastic/a": ["rule a { condition: false }"]])
        #expect(Rules.record(of: .elastic, in: folder.url)?.tag == "one")

        contents.rules[1].text = "rule b { condition: true }"
        try Rules.save(contents, from: .elastic, tag: "two", in: folder.url)
        let second = Rules.summary(in: folder.url)
        #expect(second.fingerprints["mac"] == first.fingerprints["mac"])
        #expect(second.fingerprints["windows"] != first.fingerprints["windows"])

        // A download that holds nothing, or far less, leaves what was there.
        #expect(throws: (any Error).self) { try Rules.save(Rules.Contents(), from: .elastic, tag: nil, in: folder.url) }
        #expect(Rules.summary(in: folder.url).counts == second.counts)
    }

    @Test func isAnExtraThatsOffUntilAskedFor() throws {
        #expect(!PawsSettings().usesCommunityRules)
        // Settings saved before there was a choice leave it off.
        #expect(try !JSONDecoder().decode(PawsSettings.self, from: Data("{}".utf8)).usesCommunityRules)
        var settings = PawsSettings()
        settings.usesCommunityRules = true
        #expect(try JSONDecoder().decode(PawsSettings.self, from: JSONEncoder().encode(settings)).usesCommunityRules)
    }

    @Test func areDueAgainOnceAnySourceIsADayOld() throws {
        let folder = try TemporaryFolder()
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var contents = Rules.Contents()
        contents.rules = [Rules.Rule(space: "community/forge", type: .mac, text: "rule a { condition: false }")]
        #expect(Rules.isDue(in: folder.url, now: now))
        for source in [Rules.Source.elastic, .forge] { try Rules.save(contents, from: source, tag: nil, in: folder.url, date: now) }
        // One that never came leaves them due.
        #expect(Rules.isDue(in: folder.url, now: now))
        try Rules.save(contents, from: .stalkerware, tag: nil, in: folder.url, date: now)
        #expect(!Rules.isDue(in: folder.url, now: now.addingTimeInterval(86_399)))
        #expect(Rules.isDue(in: folder.url, now: now.addingTimeInterval(86_400)))
    }

    @Test func aRuleOnlyCountsForItsOwnPlatformsFiles() {
        #expect(Rules.types(forFileStarting: [0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1]) == [.mac])
        #expect(Rules.types(forFileStarting: [0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2]) == [.mac])        // universal
        #expect(Rules.types(forFileStarting: [0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 61]) == [.web])      // a Java class
        #expect(Rules.types(forFileStarting: Array("MZ\u{0}\u{0}\u{0}\u{0}\u{0}\u{0}".utf8)) == [.windows, .mac])
        #expect(Rules.types(forFileStarting: Array("#!/bin/sh".utf8)) == nil)
        #expect(Rules.type(ofSpace: "community/linux/elastic/a.yar") == .linux)
    }

    @Test func leavesOutRulesThatFlagOrdinaryFiles() {
        func reports(_ rule: String, _ types: Set<SignatureType>? = nil) -> Bool {
            Rules.mayReport(rule, space: "community/mac/forge", onFilesOf: types)
        }
        #expect(reports("MacOS_Stealer_Thing") && reports("MacOS_Stealer_Thing", [.mac]))
        #expect(!reports("MacOS_Stealer_Thing", [.windows]))
        #expect(!reports("Macos_Infostealer_Wallets_8e469ea0"))
        #expect(!reports("ELCEEF_HTML_Smuggling_A"))
    }

    private func find(_ verdict: ScanReply.Verdict, _ name: String = "Name", _ matches: [EngineScanReply.Match] = [],
                           kind: FileKind? = nil) -> ScanRun.Detection? {
        ScanRun.detection(definitions: ScanReply(verdict, name: name), rules: EngineScanReply(matches: matches), kind: kind)
    }

    @Test func saysWhichSystemAFindIsFor() {
        func system(_ name: String, _ kind: FileKind) -> OtherSystem? { find(.threat, name, kind: kind)?.system }
        #expect(system("Win.Trojan.Agent-1", .windows) == .windows)
        #expect(system("PUA.Win.Adware.Thing-1", .archive) == .windows)
        #expect(system("Unix.Malware.Miner-1", .linux) == .linux)
        #expect(system("Andr.Trojan.Agent-1", .android) == .android)
        #expect(system("Ios.Trojan.Agent-1", .other) == .ios)
        // Whatever could do something on a Mac is a threat, whatever the definition is named for.
        for kind in [FileKind.program, .script, .document, .web, .email, .installer, .testFile] {
            #expect(system("Win.Trojan.Agent-1", kind) == nil)
        }
        #expect(system("Unix.Malware.Macos-1", .linux) == nil)
        #expect(system("Win.Test.EICAR_HDB-1", .other) == nil)
        #expect(system("Heuristics.Win.Thing", .windows) == nil)
        // A file that couldn't be told apart is never said to be harmless.
        #expect(find(.threat, "Win.Trojan.Agent-1")?.system == nil)

        func rule(_ space: String, _ name: String = "Thing") -> OtherSystem? {
            find(.clean, "Name", [.init(rule: name, space: space)], kind: .other)?.system
        }
        #expect(rule("community/windows/forge") == .windows)
        #expect(rule("community/mobile/forge", "Android_Spy") == .android)
        #expect(rule("community/mobile/forge", "iOS_Spy") == .ios)
        #expect(rule("community/mac/forge") == nil)
        #expect(rule("community/documents/forge") == nil)
    }

    @Test func whatCanHarmTheMacComesFirstAndAloneIsActedOn() {
        let mac = EngineScanReply.Match(rule: "Thing", space: "community/mac/forge")
        let both = find(.threat, "Win.Trojan.Agent-1", [mac], kind: .windows)
        #expect(both?.source == .communityRules && both?.system == nil)
        var finding = Finding(scanID: UUID(), path: "/x/setup.exe", name: "Win.Trojan.Agent-1", source: .definitions, date: Date())
        #expect(AutomaticMoves.isCertain(finding))
        finding.system = .windows
        #expect(!AutomaticMoves.isCertain(finding))
        #expect([finding].threats.isEmpty && [finding].forOtherSystems.count == 1)
        let threat = LinkChecks.threat(name: finding.name, source: finding.source, severity: .threat, system: .windows)
        #expect(threat.system == "windows" && threat.type == "windows")
    }

    @Test func knowsWhereFilesArrive() throws {
        let folder = try TemporaryFolder()
        let home = TreeWalker.usualPath(folder.url.path)
        let places = ArrivalPlaces(home: home, downloads: [home + "/Saved"], disks: ["/Volumes/Stick"])
        for path in ["/Downloads/setup.exe", "/Saved/a.apk", "/Library/Mail/V10/x.emlx", "/Library/CloudStorage/Box/a.exe"] {
            #expect(places.holds(home + path))
        }
        #expect(places.holds("/Volumes/Stick/setup.exe"))
        #expect(!places.holds("/Applications/Tool.app/Contents/setup.exe"))
        #expect(!places.holds(home + "/Projects/venv/launcher.exe"))
        // One macOS marked as downloaded arrived, wherever it is now, unless it came as part of an app.
        for path in ["Projects/got.exe", "Tool.app/Contents/part.exe"] {
            let file = folder.url.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("harmless".utf8).write(to: file)
            #expect(setxattr(file.path, "com.apple.quarantine", "0001;0;Test;", 12, 0, 0) == 0)
        }
        #expect(places.holds(home + "/Projects/got.exe"))
        #expect(!places.holds(home + "/Tool.app/Contents/part.exe"))
    }

    @Test func looksEverywhereForWhatWasChosenByHand() {
        var settings = PawsSettings()
        #expect(settings.looksOnlyAtArrivals(ScanRequest(kind: .fullSystem)))
        #expect(!settings.looksOnlyAtArrivals(ScanRequest(kind: .files, paths: ["/x"], deep: true)))
        settings.otherSystems = .everywhere
        #expect(!settings.looksOnlyAtArrivals(ScanRequest(kind: .fullSystem)))
    }

    @Test func aCommunityMatchIsOnlyEverASuspicion() throws {
        let community = EngineScanReply.Match(rule: "Thing", space: "community/mac/forge", author: "someone")
        let apple = EngineScanReply.Match(rule: "XProtect_Other", space: "XProtect.yara")
        func detection(_ verdict: ScanReply.Verdict, _ matches: [EngineScanReply.Match]) -> String? {
            find(verdict, "Name", matches).map { "\($0.source.rawValue) \($0.severity.rawValue)" }
        }
        #expect(detection(.clean, [community]) == "communityRules suspicious")
        #expect(detection(.clean, [community, apple]) == "appleRules threat")
        #expect(detection(.threat, [community]) == "definitions threat")
        #expect(detection(.suspicious, [community]) == "communityRules suspicious")
        #expect(detection(.clean, []) == nil)
        #expect(Threats.summary(name: "PUA.Win.Adware.Thing", source: .definitions)
                == "Adware for Windows, which you may not want.")
    }
}
