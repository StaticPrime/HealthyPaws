import Foundation

/// What automatic protection does with what it finds. A match by the virus definitions or Apple's rules goes to the Dog
/// House; what's only suspected stays where it is, as does anything that would need an administrator's password.
public enum AutomaticMoves {
    public struct Outcome: Sendable {
        public var moved: [DogHouseItem] = []
        /// Left where they are, for the person to decide about.
        public var left: [Finding] = []
        /// Why something certain was left.
        public var reason: String?
        /// What couldn't be moved, to be handed back as `skipping` so it isn't tried over and over.
        public var refused: Set<String> = []
    }

    /// A finding's target and what was in the file, for knowing it again.
    private static func key(_ finding: Finding) -> String { (finding.appPath ?? finding.path) + "\n" + (finding.hash ?? "") }

    /// Whether a finding is sure enough to act on without asking. ClamAV's own guesses aren't, and neither is another
    /// system's malware, which can't harm this Mac and is the person's to decide about.
    public static func isCertain(_ finding: Finding) -> Bool {
        finding.severity == .threat && !finding.name.hasPrefix("Heuristics.") && finding.system == nil
    }

    /// Whether a file is one the person has said is fine, or has taken out of the Dog House on purpose.
    public static func isSettled(_ path: String, store: PawsStore) -> Bool {
        guard let hash = FileHash.of(path: path) else { return false }
        return (try? store.isAllowed(hash: hash)) == true || (try? store.wasRestored(hash: hash)) == true
    }

    /// Moves what's certain, no more than `limit` things: a flood of matches is more likely a definition gone wrong
    /// than that many threats. Only the very file that was checked is moved, or the app that still holds it.
    public static func move(_ findings: [Finding], dogHouse: DogHouse, store: PawsStore, limit: Int,
                            skipping: Set<String> = []) -> Outcome {
        var outcome = Outcome()
        var moved: Set<String> = []
        var refused: Set<String> = []
        for finding in findings.sorted(by: { $0.severity > $1.severity }) {
            // Everything flagged inside an app goes with the app.
            let target = finding.appPath ?? finding.path
            if moved.contains(target) { continue }
            guard isCertain(finding), !refused.contains(target), !skipping.contains(key(finding)), let hash = finding.hash else {
                outcome.left.append(finding)
                continue
            }
            // It may have been replaced, rebuilt or removed since: what's there now hasn't been looked at.
            let now = FileHash.of(path: finding.path)
            guard now == hash else {
                // One that's there and can't be read is still to be decided about.
                if now == nil, FileManager.default.fileExists(atPath: finding.path) {
                    outcome.left.append(finding)
                } else {
                    setAside(finding, store: store)
                }
                continue
            }
            if (try? store.wasRestored(folder: target)) == true {
                outcome.left.append(finding)
                outcome.reason = "You restored \((target as NSString).lastPathComponent), so it was left where it is."
                continue
            }
            guard outcome.moved.count < limit else {
                outcome.left.append(finding)
                outcome.reason = "So many threats at once may mean a definition has gone wrong, so look at these first."
                continue
            }
            do {
                outcome.moved.append(try dogHouse.take(target, name: finding.name, source: finding.source, mayAsk: false))
                moved.insert(target)
            } catch {
                refused.insert(target)
                outcome.refused.insert(key(finding))
                outcome.left.append(finding)
                outcome.reason = error.localizedDescription
            }
        }
        for var finding in (try? store.openFindings()) ?? [] where moved.contains(finding.appPath ?? finding.path) {
            finding.state = .quarantined
            try? store.update(finding)
        }
        // What went with an app isn't left over.
        outcome.left.removeAll { moved.contains($0.appPath ?? $0.path) }
        return outcome
    }

    /// Closes the record of a flagged file that's no longer what was flagged, unless it's been found again since.
    private static func setAside(_ finding: Finding, store: PawsStore) {
        for var current in (try? store.findings(ids: [finding.id])) ?? []
        where current.state == .open && current.hash == finding.hash {
            current.state = .gone
            try? store.update(current)
        }
    }
}
