import Foundation
import Security
import Testing
@testable import HealthyPawsKit
import PawsWire
import PuggleLink

@Suite("HealthyPaws Link")
struct LinkTests {
    /// Whether the code at `path` meets the requirement HealthyPaws sets its callers.
    private func isLetIn(_ path: String) throws -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        try #require(SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess)
        let text = PuggleLink.requirement(PuggleLink.healthyPawsCallers)
        try #require(SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess)
        return SecStaticCodeCheckValidity(try #require(code), [], try #require(requirement)) == errSecSuccess
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    @Test("Code that's another team's, unsigned or signed by no one is turned away")
    func requirement() throws {
        #expect(try !isLetIn("/bin/ls"))   // Apple's own
        let folder = try TemporaryFolder()
        let copy = folder.path("healthypaws")
        try FileManager.default.copyItem(atPath: "/bin/ls", toPath: copy)
        // Signed with nobody's certificate, under a name HealthyPaws knows.
        try run("/usr/bin/codesign", ["--force", "--sign", "-", "--identifier", PuggleLink.healthyPawsTool, copy])
        #expect(try !isLetIn(copy))
        try run("/usr/bin/codesign", ["--remove-signature", copy])
        #expect(try !isLetIn(copy))
    }

    @Test("A connection from this unsigned test gets no answer")
    func connection() async throws {
        let listener = NSXPCListener.anonymous()
        let answering = Answering()
        listener.setConnectionCodeSigningRequirement(PuggleLink.requirement(PuggleLink.healthyPawsCallers))
        listener.delegate = answering
        listener.resume()
        defer { listener.invalidate() }
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: HealthyPawsLink.self)
        connection.resume()
        defer { connection.invalidate() }
        let answered: Bool = await withCheckedContinuation { done in
            let proxy = connection.remoteObjectProxyWithErrorHandler { @Sendable _ in done.resume(returning: false) }
            guard let service = proxy as? HealthyPawsLink else { return done.resume(returning: false) }
            service.status { _ in done.resume(returning: true) }
        }
        #expect(!answered)
    }

    @Test("What's seen of a program is kept as short plain sentences, and counts against it")
    func evidence() {
        let long = String(repeating: "a", count: 500)
        let evidence = [LinkEvidence(kind: .blocklisted, detail: "bad.example"),
                        LinkEvidence(kind: .other, detail: "it opened\nmany ports"), LinkEvidence(kind: .other, detail: "  "),
                        LinkEvidence(kind: .other, detail: long)]
        let sentences = LinkChecks.sentences(evidence, from: .guardDog)
        #expect(sentences.count == 3)
        #expect(sentences[0] == "GuardDog saw it try to reach bad.example, which is on a blocklist.")
        #expect(sentences[1] == "GuardDog reported: it openedmany ports")
        #expect(sentences[2].count < 200)
        #expect(LinkChecks.severity(.suspicious, evidence: evidence) == .threat)
        #expect(LinkChecks.severity(.suspicious, evidence: [LinkEvidence(kind: .other, detail: "x")]) == .suspicious)
    }

    @Test("Messages survive the crossing, and a kind of evidence added later is still read")
    func messages() throws {
        let report = ReportRequest(path: "/a/b", evidence: [LinkEvidence(kind: .blocklisted, detail: "x")], caller: .pMail)
        #expect(PuggleLink.decode(ReportRequest.self, from: PuggleLink.encode(report)) == report)
        let later = Data(#"{"kind":"somethingNew","detail":"x","date":0}"#.utf8)
        #expect(PuggleLink.decode(LinkEvidence.self, from: later)?.kind == .other)
        let threats = [LinkChecks.threat(name: "Win.Trojan.Agent-1", source: .definitions, severity: .suspicious)]
        #expect(threats[0].type == "windows" && !threats[0].isCertain)
        #expect(LinkChecks.result(of: threats) == .suspicious)
        #expect(LinkChecks.result(of: []) == .clean)
        #expect(LinkChecks.threat(name: "x", source: .appleRules, severity: .threat).type == "mac")
    }

    @Test("An email is checked for phishing alone, and what ClamAV finds in its links counts as email")
    func phishing() {
        let settings = PawsSettings()
        #expect(settings.types(for: .pMail, purpose: .phishing) == [.mac, .email])
        #expect(settings.types(for: .pMail, purpose: .file) == settings.types(for: .pMail))
        let spoofed = "Heuristics.Phishing.Email.SpoofedDomain"
        #expect(LinkChecks.type(of: spoofed, source: .definitions) == .email)
        #expect(Threats.summary(name: spoofed, source: .definitions).contains("phishing"))
        let request = ScanFileRequest(name: "message.eml", caller: .pMail, purpose: .phishing)
        #expect(PuggleLink.decode(ScanFileRequest.self, from: PuggleLink.encode(request)) == request)
        // A request that doesn't say what for asks for the file to be checked.
        let plain = Data(#"{"name":"a","caller":"pMail"}"#.utf8)
        #expect(PuggleLink.decode(ScanFileRequest.self, from: plain)?.purpose == nil)
    }

    @Test("Finds what starts a program, and tells programs from other files")
    func starting() throws {
        let folder = try TemporaryFolder()
        let home = folder.url.resolvingSymlinksInPath().path
        let app = home + "/Some.app"
        let program = try folder.write("Some.app/Contents/MacOS/Some", "#!/bin/sh\n", mode: 0o755)
        func agent(_ name: String, _ starts: String) throws {
            try folder.write("Library/LaunchAgents/\(name).plist", """
                <?xml version="1.0" encoding="UTF-8"?>
                <plist version="1.0"><dict><key>ProgramArguments</key><array><string>\(starts)</string></array></dict></plist>
                """)
        }
        try agent("inside", home + "/Some.app/Contents/MacOS/Some")
        try agent("other", home + "/Some.apple")
        let found = StartupItems.starting(app, home: home, folders: [])
        #expect(found.map { ($0 as NSString).lastPathComponent } == ["inside.plist"])
        #expect(LinkChecks.isProgram(app) && LinkChecks.isProgram(program))
        #expect(!LinkChecks.isProgram(try folder.write("notes.txt", "x")) && !LinkChecks.isProgram(home))
    }

    private final class Answering: NSObject, NSXPCListenerDelegate, HealthyPawsLink {
        func listener(_: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            connection.exportedInterface = NSXPCInterface(with: HealthyPawsLink.self)
            connection.exportedObject = self
            connection.resume()
            return true
        }

        func status(reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
        func consent(_: Data, reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
        func scanFile(_: FileHandle, request _: Data, reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
        func report(_: Data, reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
        func moveToDogHouse(_: Data, reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
        func markSafe(_: FileHandle, request _: Data, reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
        func quickScan(_: Data, reply: @escaping @Sendable (Data) -> Void) { reply(Data()) }
    }

    @Test("Of two answers the later stands: catches an app turned off in one place staying on in the other")
    func consent() {
        let earlier = Date(timeIntervalSince1970: 100), later = Date(timeIntervalSince1970: 200)
        let unasked = LinkConsent(), yes = LinkConsent(isOn: true, date: earlier), no = LinkConsent(isOn: false, date: later)
        #expect(unasked.merged(with: yes) == yes)
        #expect(yes.merged(with: unasked) == yes)
        #expect(yes.merged(with: no) == no)
        #expect(no.merged(with: yes) == no)
        // That the question is up over there says nothing about the answer here.
        #expect(unasked.merged(with: LinkConsent(isAsking: true)) == unasked)
    }

    @Test("What GuardDog and PMail send is checked with the types chosen for each: all of them to begin with")
    func partnerTypes() throws {
        var settings = PawsSettings()
        #expect(settings.types(for: .guardDog) == SignatureType.allCases)
        #expect(settings.types(for: .pMail) == SignatureType.allCases)
        settings.guardDogTypes = [.windows]
        #expect(settings.types(for: .guardDog) == [.mac, .windows])
        #expect(settings.types(for: .pMail) == SignatureType.allCases)
        settings.pMailTypes = [.documents]
        #expect(settings.types(for: .pMail) == [.mac, .documents])
        // The email check has its own, and the command still tries them all.
        #expect(settings.types(for: .pMail, purpose: .phishing) == [.mac, .email])
        #expect(settings.types(for: .tool) == SignatureType.allCases)
        // What was chosen is kept.
        let kept = try JSONDecoder().decode(PawsSettings.self, from: JSONEncoder().encode(settings))
        #expect(kept.pMailTypes == [.documents] && kept.guardDogTypes == [.windows])
    }

    @Test("TidyPaws' Quick Scan request survives the crossing, and is for Mac threats alone")
    func quickScanRequest() {
        let request = QuickScanRequest(caller: .tidyPaws)
        #expect(PuggleLink.decode(QuickScanRequest.self, from: PuggleLink.encode(request)) == request)
        #expect(PuggleLink.decode(QuickScanRequest.self, from: Data(#"{"caller":"tidyPaws"}"#.utf8)) == request)
        #expect(PuggleLink.decode(QuickScanRequest.self, from: Data(#"{"caller":"nobody"}"#.utf8)) == nil)
        // No column of its own on the Definitions page, and no more than a Quick Scan started here looks for.
        let settings = PawsSettings()
        #expect(settings.types(for: .tidyPaws) == [.mac])
        #expect(settings.types(for: ScanRequest(kind: .quick)) == [.mac])
    }

    @Test("A status from a HealthyPaws before TidyPaws is still read, with nothing said of scans")
    func olderStatus() throws {
        let older = Data(#"{"version":"1.0.3","protectionOn":true,"isReady":true,"fullDiskAccess":true}"#.utf8)
        let status = try #require(PuggleLink.decode(HealthyPawsStatus.self, from: older))
        #expect(status.version == "1.0.3" && status.protectionOn && status.isReady && status.fullDiskAccess)
        #expect(status.canQuickScan == nil && status.isScanning == nil && status.lastScan == nil && status.openThreats == nil)
        let now = HealthyPawsStatus(version: "1.0.4", protectionOn: true, isReady: true, canQuickScan: true, isScanning: false,
                                    lastScan: LinkScanSummary(name: "Quick Scan", finished: Date(timeIntervalSince1970: 100),
                                                              threats: 2),
                                    openThreats: 1)
        #expect(PuggleLink.decode(HealthyPawsStatus.self, from: PuggleLink.encode(now)) == now)
        // And the window still reads an older Helper's Integrations, without a TidyPaws row it can't fill.
        let integrations = Data(#"{"guardDogInstalled":true,"guardDogLinked":false,"pMailInstalled":false}"#.utf8)
        let read = try JSONDecoder().decode(IntegrationsStatus.self, from: integrations)
        #expect(read.guardDogInstalled && read.tidyPawsInstalled == nil && read.tidyPawsAsked == nil)
    }

    @Test("TidyPaws' answer is merged like the others', the later standing, and kept under its name")
    func tidyPawsConsent() throws {
        let earlier = Date(timeIntervalSince1970: 100), later = Date(timeIntervalSince1970: 200)
        let request = ConsentRequest(consent: LinkConsent(isOn: true, date: later, isAsking: true), caller: .tidyPaws)
        let sent = try #require(PuggleLink.decode(ConsentRequest.self, from: PuggleLink.encode(request)))
        #expect(sent == request)
        let here = LinkConsent(isOn: false, date: earlier)
        let merged = here.merged(with: sent.consent)
        #expect(merged.isOn == true && merged.date == later)
        // TidyPaws asking in its own window is nothing HealthyPaws has on its screen.
        #expect(!merged.isAsking)
        #expect(merged.merged(with: here) == merged)
        // As HealthyPaws Helper keeps them between runs.
        var links: [String: LinkConsent] = [LinkCaller.pMail.rawValue: LinkConsent(isOn: false, date: earlier)]
        links[sent.caller.rawValue] = merged
        let kept = try JSONDecoder().decode([String: LinkConsent].self, from: JSONEncoder().encode(links))
        #expect(kept[LinkCaller.tidyPaws.rawValue] == merged && kept[LinkCaller.pMail.rawValue]?.isOn == false)
    }

    @Test("Nothing is done for TidyPaws, a Quick Scan included, until someone says yes")
    func tidyPawsRefused() {
        let off = "Working with TidyPaws is turned off in HealthyPaws."
        #expect(LinkChecks.refusal(for: .tidyPaws, consent: LinkConsent()) == off)
        #expect(LinkChecks.refusal(for: .tidyPaws, consent: LinkConsent(isOn: false, date: Date())) == off)
        #expect(LinkChecks.refusal(for: .tidyPaws, consent: LinkConsent(isOn: true, date: Date())) == nil)
        // A yes to another app is no yes to TidyPaws, and the command only tries things out.
        #expect(LinkChecks.refusal(for: .pMail, consent: LinkConsent()) == "Working with PMail is turned off in HealthyPaws.")
        #expect(LinkChecks.refusal(for: .tool, consent: LinkConsent()) == nil)
    }
}
