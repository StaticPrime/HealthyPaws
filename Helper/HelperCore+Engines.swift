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
        let reply = await withCheckedContinuation { done in
            scanner.load(types, community: settings.usesCommunityRules) { done.resume(returning: $0) }
        }
        guard let summary = reply.summary, reply.error == nil else {
            return (nil, reply.error ?? "The virus definitions couldn’t be loaded.")
        }
        saved.definitions.counts = summary.counts
        saved.definitions.versions = summary.versions
        saved.fingerprints = summary.fingerprints
        let rules = await loadRules(types)
        save()
        // A file is checked again when what it was checked by changes.
        var keys: ScanCache.Keys = ["app": version, "bytecode": String(summary.versions.bytecode)]
        for type in types { keys[type.rawValue] = summary.fingerprints[type.rawValue] ?? String(summary.versions.daily) }
        if let apple = rules.apple { keys["apple"] = apple }
        for (type, fingerprint) in rules.community { keys["rules-\(type)"] = fingerprint }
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

    /// Compiles Apple's rules, and the community rules of these types, in the engine. Returns Apple's version, or nil
    /// when they couldn't be used, and what the community rules of each type are.
    private func loadRules(_ types: [SignatureType]) async -> (apple: String?, community: [String: String]) {
        let apple = AppleRules.newest()
        let usesCommunity = settings.usesCommunityRules
        let folder = usesCommunity ? PawsIdentifiers.rulesFolder() : nil
        let wanted = Set(types.map(\.rawValue))
        let community = (folder.map(CommunityRules.summary)?.fingerprints ?? [:]).filter { wanted.contains($0.key) }
        if apple == nil { saved.definitions.appleRules = 0 }
        guard apple != nil || !community.isEmpty else { return (nil, [:]) }
        var key = "\(apple?.version ?? "")|" + community.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }
            .joined(separator: ",")
        #if DEBUG
        let testsWindows = usesCommunity && types.contains(.windows)
        key += testsWindows ? "|test-windows" : ""
        #endif
        if key == rulesLoaded, engine.isCompiled { return (apple?.version, community) }

        // The community's are thousands of rules, read from disk.
        let sources = await Task.detached(priority: .utility) {
            var sources = community.isEmpty ? [:] : folder.map { CommunityRules.load(types, from: $0) } ?? [:]
            for (name, text) in apple?.sources() ?? [:] { sources[name] = [text] }
            #if DEBUG
            // A rule that matches a harmless marker, so programs and scripts can be tested without malware. Only a small
            // script counts, so that HealthyPaws' own debug builds and source, which hold the marker too, aren't taken
            // for threats.
            sources["HealthyPawsTest"] = ["rule HealthyPaws_Test { strings: $a = \"# HEALTHYPAWS-HARMLESS-TEST-MARKER\" "
                + "condition: filesize < 4KB and uint16(0) == 0x2123 and $a }"]
            // The same for Windows, as one of the community's: for what's said and done about another system's files.
            if testsWindows {
                sources[CommunityRules.space + "windows/healthypaws"] = ["rule HealthyPaws_Test_Windows { strings: $a = "
                    + "\"HEALTHYPAWS-HARMLESS-WINDOWS-MARKER\" condition: filesize < 4KB and uint16(0) == 0x5a4d and $a }"]
            }
            #endif
            return Wire.encode(sources)
        }.value
        let reply = await withCheckedContinuation { done in engine.compile(sources) { done.resume(returning: $0) } }
        if let error = reply.error { log.error("Rules: \(error, privacy: .public)") }
        if apple != nil { saved.definitions.appleRules = reply.rules - reply.community }
        rulesLoaded = reply.rules > 0 ? key : nil
        return rulesLoaded == nil ? (nil, [:]) : (apple?.version, community)
    }
}
