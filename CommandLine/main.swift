import Foundation
import PawsWire
import PuggleLink

// The `healthypaws` command: it asks HealthyPaws what GuardDog and PMail will ask, so the Link can be tried before they
// use it. HealthyPaws knows it by its code signature, and answers no unsigned copy.

let usage = """
    usage: healthypaws status
           healthypaws scan [--move] FILE...
           healthypaws mail FILE...
           healthypaws report PROGRAM [--blocklisted HOST]... [--saw TEXT]...

    status   how HealthyPaws and its definitions stand
    scan     has each file checked with every definition type; --move puts what's flagged in the Dog House
    mail     has each email, saved as it came from its server, checked for phishing alone
    report   has a program, and what starts it, checked, along with what was seen of it

    It exits with 0 when nothing was flagged, 1 when something was, and 2 when it couldn't ask or check.
    """

func complain(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

func show(_ path: String, _ verdict: LinkVerdict) {
    switch verdict.result {
    case .clean: print("\(path): clean (\(verdict.checked) checked)")
    case .failed: complain("\(path): \(verdict.error ?? "couldn’t be checked")")
    case .suspicious, .threat:
        for threat in verdict.threats {
            print("\(threat.path ?? path): \(threat.isCertain ? "THREAT" : "SUSPICIOUS") \(threat.name) [\(threat.type)]")
            print("    \(threat.reason)")
        }
    }
}

/// What the exit status says: something flagged counts for more than something that couldn't be checked.
func status(of results: [LinkVerdict.Result]) -> Int32 {
    if results.contains(where: { $0 == .threat || $0 == .suspicious }) { return 1 }
    return results.contains(.failed) ? 2 : 0
}

func run(_ arguments: [String]) async throws -> Int32 {
    var rest = Array(arguments.dropFirst())
    switch arguments.first {
    case "status" where rest.isEmpty:
        let status = try await HealthyPawsClient(team: PawsIdentifiers.team).status()
        print("HealthyPaws \(status.version)")
        print("Automatic protection: \(status.protectionOn ? "on" : "off")")
        print("Full Disk Access: \(status.fullDiskAccess ? "given" : "not given")")
        let built = status.definitionsDate?.formatted(date: .abbreviated, time: .shortened) ?? "date unknown"
        print("Virus definitions: \(status.isReady ? "from \(built)" : "not downloaded yet")")
        return 0

    case "scan" where !rest.isEmpty, "mail" where !rest.isEmpty:
        let purpose: LinkPurpose = arguments.first == "mail" ? .phishing : .file
        let move = rest.contains("--move")
        rest.removeAll { $0 == "--move" }
        let client = HealthyPawsClient(team: PawsIdentifiers.team)
        var results: [LinkVerdict.Result] = []
        for path in rest {
            guard let file = FileHandle(forReadingAtPath: path) else {
                complain("\(path): couldn’t be opened")
                results.append(.failed)
                continue
            }
            let verdict = try await client.scan(file, name: (path as NSString).lastPathComponent, caller: .tool,
                                                purpose: purpose)
            show(path, verdict)
            results.append(verdict.result)
            if move, verdict.canMove {
                print("    \(try await client.moveToDogHouse(verdict.id).error ?? "Moved to the Dog House.")")
            }
        }
        return rest.isEmpty ? 2 : status(of: results)

    case "report" where !rest.isEmpty:
        let program = URL(fileURLWithPath: rest.removeFirst()).standardizedFileURL.path
        var evidence: [LinkEvidence] = []
        while rest.count >= 2, ["--blocklisted", "--saw"].contains(rest[0]) {
            evidence.append(LinkEvidence(kind: rest[0] == "--blocklisted" ? .blocklisted : .other, detail: rest[1]))
            rest.removeFirst(2)
        }
        guard rest.isEmpty else { break }
        let report = ReportRequest(path: program, evidence: evidence, caller: .tool)
        let verdict = try await HealthyPawsClient(team: PawsIdentifiers.team).report(report)
        show(program, verdict)
        return status(of: [verdict.result])

    case nil, "help", "--help", "-h":
        print(usage)
        return 0

    default:
        break
    }
    complain(usage)
    return 2
}

do {
    exit(try await run(Array(CommandLine.arguments.dropFirst())))
} catch let error as HealthyPawsClient.Unreachable {
    complain(error.localizedDescription)
    if let cause = error.cause { complain("(\(cause))") }
    exit(2)
} catch {
    complain(error.localizedDescription)
    exit(2)
}
