import PawsWire

extension SignatureType {
    var title: String {
        switch self {
        case .mac: "Mac"
        case .windows: "Windows"
        case .documents: "Documents"
        case .linux: "Linux and Unix"
        case .web: "Web pages and scripts"
        case .mobile: "Android, iPhone and iPad"
        case .email: "Email and phishing"
        case .media: "Images, media and archives"
        case .other: "Other"
        }
    }

    var explanation: String {
        switch self {
        case .mac: "Mac programs, installers and scripts. Always checked."
        case .windows: "Threats you could pass on to someone with a PC."
        case .documents: "Office documents and PDFs that carry attacks."
        case .linux: "Programs aimed at Linux and Unix computers."
        case .web: "Harmful code in saved web pages and web scripts."
        case .mobile: "Apps and files that attack phones and tablets."
        case .email: "Scam and phishing messages."
        case .media: "Pictures, sound and archives built to break the app that opens them."
        case .other: "Everything that fits nowhere else."
        }
    }
}
