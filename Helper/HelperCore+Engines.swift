import Foundation
import HealthyPawsKit
import os
import PawsWire

extension HelperCore {
    /// What the engines hold, ready to check files with.
    nonisolated struct Loaded: Sendable {
        var types: Set<SignatureType>
        /// What those definitions are, to tell which files need checking again.
        var keys: ScanCache.Keys
    }

    /// Loads the definitions of these types and Apple's rules, which is quick when they're loaded already. Returns why
    /// it couldn't, if it couldn't.
    func loadEngines(_ types: [SignatureType]) async -> (loaded: Loaded?, error: String?) {
        let reply = await withCheckedContinuation { done in scanner.load(types) { done.resume(returning: $0) } }
        guard let summary = reply.summary, reply.error == nil else {
            return (nil, reply.error ?? "The virus definitions couldn’t be loaded.")
        }
        saved.definitions.counts = summary.counts
        saved.definitions.versions = summary.versions
        saved.fingerprints = summary.fingerprints
        let rules = await loadRules()
        save()
        // A file is checked again when what it was checked by changes.
        var keys: ScanCache.Keys = ["app": version, "bytecode": String(summary.versions.bytecode)]
        for type in types { keys[type.rawValue] = summary.fingerprints[type.rawValue] ?? String(summary.versions.daily) }
        if let rules { keys["apple"] = rules }
        let loaded = Loaded(types: Set(types), keys: keys)
        engines = loaded
        return (loaded, nil)
    }

    /// What automatic protection checks files with. What a scan or another check is using is left as it is.
    func enginesForProtection() async -> Loaded? {
        var types = settings.types(deep: settings.protectionIsDeep)
        // A scan being got ready has the engines first, and only one load is made for protection at a time. A check for
        // another app that loaded fewer types than protection needs is left to finish.
        while preparing != nil || loadingForProtection != nil || isLoadingForLink
                || linkHolds.map({ !$0.isSuperset(of: types) }) == true {
            try? await Task.sleep(for: .milliseconds(200))
        }
        closing?.cancel()
        if run != nil || protector?.holds != nil || linkHolds != nil, let engines { return engines }
        // The email definitions a check of PMail's mail added stay in: taking them out only to load them again for the
        // next email would take longer than keeping them.
        if let engines, engines.types == Set(types).union([.email]) { types = SignatureType.allCases.filter(engines.types.contains) }
        // Said while it loads, so a scan doesn't slip in a load of its own and leave these checked with fewer types.
        loadingForProtection = Set(types)
        defer { loadingForProtection = nil }
        return await loadEngines(types).loaded
    }

    /// The engines' memory goes back once nothing more has come for a few minutes.
    func unloadLater() {
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5 * 60))
            guard !Task.isCancelled, let self, !isScanning, protector?.isBusy != true, linkChecks == 0 else { return }
            scanner.close()
            engine.close()
            engines = nil
        }
    }

    /// Compiles Apple's rules in the engine. Returns their version, or nil when they couldn't be used.
    private func loadRules() async -> String? {
        guard let rules = AppleRules.newest() else {
            saved.definitions.appleRules = 0
            return nil
        }
        if rules.version == rulesVersion, engine.isCompiled { return rules.version }
        var sources = rules.sources()
        #if DEBUG
        // A rule that matches a harmless marker, so programs and scripts can be tested without malware. Only a small
        // script counts, so that HealthyPaws' own debug builds and source, which hold the marker too, aren't taken for
        // threats.
        sources["HealthyPawsTest"] = "rule HealthyPaws_Test { strings: $a = \"# HEALTHYPAWS-HARMLESS-TEST-MARKER\" "
            + "condition: filesize < 4KB and uint16(0) == 0x2123 and $a }"
        #endif
        let reply = await withCheckedContinuation { done in engine.compile(sources) { done.resume(returning: $0) } }
        if let error = reply.error { log.error("Apple’s rules: \(error, privacy: .public)") }
        saved.definitions.appleRules = reply.rules
        rulesVersion = reply.rules > 0 ? rules.version : nil
        return rulesVersion
    }
}
