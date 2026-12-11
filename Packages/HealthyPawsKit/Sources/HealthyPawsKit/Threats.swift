import Foundation

/// What a definition's or rule's name means, in plain words.
public enum Threats {
    private static let categories: [String: String] = [
        "trojan": "A Trojan", "malware": "Malware", "virus": "A virus", "worm": "A worm", "adware": "Adware",
        "spyware": "Spyware", "ransomware": "Ransomware", "downloader": "A downloader", "dropper": "A dropper",
        "exploit": "An exploit", "keylogger": "A keylogger", "rootkit": "A rootkit", "backdoor": "A backdoor",
        "coinminer": "A coin miner", "phishing": "A phishing attempt", "packed": "A suspicious packed program",
        "tool": "A hacking tool", "stealer": "A password stealer", "infostealer": "A password stealer",
    ]
    private static let platforms: [String: String] = [
        "osx": "for the Mac", "macos": "for the Mac", "win": "for Windows", "unix": "for Linux", "andr": "for Android",
        "ios": "for iPhone and iPad", "doc": "in a document", "xls": "in a spreadsheet", "pdf": "in a PDF",
        "html": "in a web page", "js": "in a script", "email": "in an email", "py": "in a Python script",
    ]

    /// One line on what was found.
    public static func summary(name: String, source: DetectionSource) -> String {
        if name.hasPrefix("Eicar") || name.contains("EICAR") {
            return "The standard antivirus test file. It’s harmless."
        }
        if name.hasPrefix("Heuristics.Phishing.") { return "It looks like phishing: a link in it doesn’t go where it says." }
        if name.hasPrefix("Heuristics.") { return "Something about this file looks suspicious." }
        switch source {
        case .appleRules:
            return "Apple’s own malware rules recognise it."
        case .definitions:
            let parts = name.split(separator: ".").map { $0.lowercased() }
            guard parts.count >= 2 else { return "It matches a known threat." }
            let what = categories[parts[1]] ?? "A threat"
            return platforms[parts[0]].map { "\(what) \($0)." } ?? "\(what)."
        }
    }

    /// The name shown for a match of one of Apple's rules.
    public static func appleName(rule: String, description: String?) -> String {
        if let description, !description.isEmpty { return description }
        return rule.hasPrefix("XProtect_") ? String(rule.dropFirst("XProtect_".count)) : rule
    }
}
