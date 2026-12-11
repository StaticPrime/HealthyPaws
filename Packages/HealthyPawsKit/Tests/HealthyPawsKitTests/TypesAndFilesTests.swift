import Foundation
import Testing
@testable import HealthyPawsKit
import PawsWire

@Suite("Definition types and file kinds")
struct TypesAndFilesTests {
    @Test("A definition's platform decides its type", arguments: [
        ("Osx.Trojan.Agent-1", SignatureType.mac), ("Multios.Coinminer.Miner-6781728-2", .mac),
        ("Unix.Malware.Macos-9970012-0", .mac), ("Win.Trojan.Agent-1", .windows), ("Doc.Dropper.Agent-1", .documents),
        ("Unix.Trojan.Mirai-1", .linux), ("Html.Phishing.Bank-1", .web), ("Andr.Malware.Agent-1", .mobile),
        ("Ios.Malware.Agent-1", .mobile), ("Email.Phishing.Card-1", .email), ("Img.Exploit.CVE-1", .media),
        ("Zzz.Thing-1", .other), ("PUA.Osx.Adware.Thing-1", .mac), ("BC.Win.Virus.Sality-1", .windows),
    ])
    func types(name: String, type: SignatureType) {
        #expect(SignatureType.type(of: name) == type)
    }

    @Test("The test definitions are loaded whatever is chosen", arguments: [
        "Eicar-Signature", "Eicar-Test-Signature", "Clamav.Test.File-6",
    ])
    func alwaysLoaded(name: String) {
        #expect(SignatureType.type(of: name) == nil)
    }

    @Test("The lists of sites phishing imitates are email definitions, whatever the sites are called", arguments: [
        ("phishing", "H:paypal.com", SignatureType.email), ("phishing", "M:signin.macos.example.com:example.com", .email),
        ("ndb", "Win.Trojan.Agent-1", .windows), ("ldb", "Osx.Trojan.Agent-1", .mac),
    ])
    func phishingLists(loadedAs: String, name: String, type: SignatureType) {
        let found = name.withCString { name in loadedAs.withCString { SignatureType.type(ofName: name, loadedAs: $0) } }
        #expect(found == type)
    }

    private func kind(_ text: String, name: String = "file", executable: Bool = false) -> FileKind {
        .of(name: name, head: Array(text.utf8), executable: executable)
    }

    @Test("Files are told apart by what's in them")
    func kinds() {
        #expect(FileKind.of(name: "tool", head: [0xCF, 0xFA, 0xED, 0xFE, 0, 0]) == .program)
        #expect(FileKind.of(name: "renamed.jpg", head: [0xCA, 0xFE, 0xBA, 0xBE, 0, 0]) == .program)
        #expect(kind("#!/bin/sh\n") == .script)
        #expect(kind("echo hi\n", name: "install.command") == .script)
        #expect(kind("export PATH\n", name: ".zshrc") == .script)
        #expect(kind("xar!....", name: "Setup.pkg") == .installer)
        #expect(kind("PK\u{3}\u{4}....", name: "thing.zip") == .archive)
        #expect(kind("PK\u{3}\u{4}....", name: "report.docx") == .document)
        #expect(kind("%PDF-1.7", name: "a.pdf") == .document)
        #expect(kind("<?xml version=\"1.0\"?>\n<!DOCTYPE plist PUBLIC", name: "agent") == .settings)
        #expect(kind("MZ\u{90}\u{0}", name: "setup.exe") == .windows)
        #expect(kind("X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD", name: "eicar.txt") == .testFile)
        #expect(kind("just some notes", name: "notes.txt") == .other)
        #expect(kind("just some notes", name: "notes", executable: true) == .script)
        let trailer = Array("koly".utf8) + [UInt8](repeating: 0, count: 508)
        #expect(FileKind.of(name: "image", head: [0x78, 0x9C], tail: trailer) == .diskImage)
    }

    @Test("Standard reads Mac threats' kinds; Deep adds the chosen ones")
    func checked() {
        let standard: Set<SignatureType> = [.mac]
        let deep = standard.union([.windows, .documents])
        for kind in [FileKind.program, .script, .installer, .archive, .diskImage, .settings, .testFile] {
            #expect(kind.isChecked(types: standard, everyFileType: false))
        }
        for kind in [FileKind.windows, .document, .web, .media, .other] {
            #expect(!kind.isChecked(types: standard, everyFileType: false))
        }
        #expect(FileKind.windows.isChecked(types: deep, everyFileType: false))
        #expect(!FileKind.web.isChecked(types: deep, everyFileType: false))
        #expect(FileKind.other.isChecked(types: standard, everyFileType: true))
    }

    @Test("Names are put in plain words")
    func plainWords() {
        #expect(Threats.summary(name: "Osx.Trojan.Amos-1", source: .definitions) == "A Trojan for the Mac.")
        #expect(Threats.summary(name: "Win.Ransomware.Thing-1", source: .definitions) == "Ransomware for Windows.")
        #expect(Threats.summary(name: "Eicar-Signature", source: .definitions).contains("harmless"))
        #expect(Threats.appleName(rule: "XProtect_MACOS_1940318", description: "MACOS.1940318") == "MACOS.1940318")
        #expect(Threats.appleName(rule: "XProtect_MACOS_1940318", description: nil) == "MACOS_1940318")
    }

    @Test("Deep Scan loads Mac and the chosen types; Standard only Mac")
    func settingsTypes() throws {
        var settings = PawsSettings()
        #expect(settings.types(deep: false) == [.mac])
        #expect(settings.types(deep: true) == SignatureType.allCases)
        settings.deepTypes = []
        #expect(settings.types(deep: true) == [.mac])
        // Each scan has its own choice, and a Quick Scan is for Mac threats whatever is chosen.
        settings.systemTypes = [.windows]
        settings.deepTypes = [.web, .documents]
        let profile = ScanProfile(name: "Post", types: [.email])
        settings.profiles = [profile]
        func types(_ kind: ScanKind, deep: Bool = false) -> [SignatureType] {
            settings.types(for: ScanRequest(kind: kind, deep: deep, profile: kind == .profile ? profile.id : nil))
        }
        #expect(types(.quick) == [.mac])
        #expect(types(.system) == [.mac, .windows])
        #expect(types(.fullSystem) == [.mac, .documents, .web])
        #expect(types(.files) == [.mac] && types(.files, deep: true) == [.mac, .documents, .web])
        #expect(types(.profile) == [.mac, .email])
        let kept = try JSONDecoder().decode(PawsSettings.self, from: JSONEncoder().encode(settings))
        #expect(kept == settings)
        #expect(PawsSettings().systemTiming.every == .week && PawsSettings().deepTiming.every == .month)
        // Settings saved by another version keep what they have.
        let older = try JSONDecoder().decode(PawsSettings.self, from: Data(#"{"startAtLogin":false,"deepTypes":["windows","gone","mac"]}"#.utf8))
        #expect(!older.startAtLogin && older.deepTypes == [.windows] && older.showsMenuBarIcon)
    }

    @Test("The newer copy of Apple's rules is used")
    func appleRules() throws {
        let folder = try TemporaryFolder()
        for (name, version) in [("old", "5300"), ("new", "5377")] {
            let contents = "\(name)/XProtect.bundle/Contents"
            try folder.write("\(contents)/Resources/XProtect.yara", "rule r { condition: false }")
            let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": version],
                                                           format: .xml, options: 0)
            try plist.write(to: folder.url.appendingPathComponent("\(contents)/Info.plist"))
        }
        let found = AppleRules.newest(in: ["old", "new", "missing"].map { folder.path("\($0)/XProtect.bundle") })
        #expect(found?.version == "5377")
        #expect(found?.sources().keys.sorted() == ["XProtect.yara"])
    }
}
