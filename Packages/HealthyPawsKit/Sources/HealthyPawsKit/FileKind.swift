import Foundation
import PawsWire

/// What a file is, told by its first bytes (and, where those say nothing, its name). Scans only read through the kinds
/// that can carry what they look for.
public enum FileKind: String, Sendable, CaseIterable {
    /// A Mac program or library.
    case program
    case script, installer, archive, diskImage
    /// Property lists and configuration profiles.
    case settings
    /// The standard antivirus test file.
    case testFile
    case windows, linux, android, document, web, email, media, other

    /// How much of the start of a file `of` needs.
    public static let headLength = 512

    public static func of(name: String, head: [UInt8], tail: [UInt8] = [], executable: Bool = false) -> FileKind {
        func starts(_ bytes: [UInt8], at offset: Int = 0) -> Bool {
            head.count >= offset + bytes.count && head[offset ..< offset + bytes.count].elementsEqual(bytes)
        }
        func starts(_ text: String, at offset: Int = 0) -> Bool { starts(Array(text.utf8), at: offset) }
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension

        if starts("X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR") { return .testFile }
        // Mach-O, thin or universal. Java classes start like a universal program, and can run too.
        if starts([0xCF, 0xFA, 0xED, 0xFE]) || starts([0xCE, 0xFA, 0xED, 0xFE]) || starts([0xFE, 0xED, 0xFA, 0xCF])
            || starts([0xFE, 0xED, 0xFA, 0xCE]) || starts([0xCA, 0xFE, 0xBA, 0xBE]) || starts([0xCA, 0xFE, 0xBA, 0xBF]) {
            return .program
        }
        if starts("#!") || starts("FasdUAS") { return .script }
        if starts("xar!") { return .installer }
        if tail.count >= 512, Array(tail[tail.count - 512 ..< tail.count - 508]) == Array("koly".utf8) { return .diskImage }
        if ["dmg", "iso", "img", "toast", "sparseimage", "cdr"].contains(ext) { return .diskImage }
        if starts("bplist0") || starts("<!DOCTYPE plist") || (starts("<?xml") && contains(head, "<!DOCTYPE plist"))
            || starts("<plist") {
            return .settings
        }
        if ["mobileconfig", "plist", "provisionprofile", "mobileprovision"].contains(ext) { return .settings }

        // Office files and Android apps are zip files too, so their names say which they are.
        if ["docx", "docm", "xlsx", "xlsm", "pptx", "pptm", "odt", "ods", "odp", "pages", "numbers", "key", "epub",
            "doc", "xls", "ppt", "one", "hwp"].contains(ext) { return .document }
        if ["apk", "aab", "dex"].contains(ext) || starts("dex\n") { return .android }
        if starts("PK\u{3}\u{4}") || starts("PK\u{5}\u{6}") || starts([0x1F, 0x8B]) || starts("BZh")
            || starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) || starts([0x28, 0xB5, 0x2F, 0xFD])
            || starts([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) || starts("Rar!") || starts("!<arch>") || starts("070707")
            || starts("070701") || starts("ustar", at: 257) {
            return .archive
        }
        if starts("MZ") || starts("MSCF") || starts([0x4C, 0x00, 0x00, 0x00, 0x01, 0x14, 0x02, 0x00]) { return .windows }
        if starts([0x7F, 0x45, 0x4C, 0x46]) { return .linux }
        if starts("%PDF-") || starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) || starts("{\\rtf") {
            return .document
        }
        // Scripts without a first line that says so.
        if ["sh", "zsh", "bash", "command", "tool", "py", "pyc", "rb", "pl", "js", "mjs", "cjs", "jxa", "applescript",
            "scpt", "workflow", "terminal"].contains(ext) { return .script }
        if [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".bashrc", ".bash_profile", ".profile"].contains(lower) {
            return .script
        }
        if ["ps1", "vbs", "vbe", "bat", "cmd", "scr", "hta", "wsf", "reg", "msi", "exe", "dll"].contains(ext) {
            return .windows
        }
        if ["html", "htm", "xhtml", "php", "asp", "aspx", "jsp", "svg", "swf"].contains(ext)
            || starts("<!DOCTYPE html") || starts("<html") || starts("<?php") { return .web }
        if ["eml", "emlx", "mbox", "msg"].contains(ext) || starts("Return-Path:") || starts("Delivered-To:") {
            return .email
        }
        if starts([0xFF, 0xD8, 0xFF]) || starts([0x89, 0x50, 0x4E, 0x47]) || starts("GIF8") || starts("ftyp", at: 4)
            || starts("ID3") || starts("RIFF") || starts("OggS") || starts("fLaC") || starts([0x49, 0x49, 0x2A, 0x00])
            || starts([0x4D, 0x4D, 0x00, 0x2A]) || starts([0x1A, 0x45, 0xDF, 0xA3]) {
            return .media
        }
        // A file someone made executable can be run by a shell, whatever it holds.
        if executable { return .script }
        return .other
    }

    private static func contains(_ bytes: [UInt8], _ text: String) -> Bool {
        let needle = Array(text.utf8)
        guard bytes.count >= needle.count else { return false }
        return (0 ... bytes.count - needle.count).contains { bytes[$0 ..< $0 + needle.count].elementsEqual(needle) }
    }

    /// Whether a scan with these definition types reads files of this kind.
    public func isChecked(types: Set<SignatureType>, everyFileType: Bool) -> Bool {
        if everyFileType { return true }
        return switch self {
        case .program, .script, .installer, .archive, .diskImage, .settings, .testFile: true
        case .windows: types.contains(.windows)
        case .linux: types.contains(.linux)
        case .android: types.contains(.mobile)
        case .document: types.contains(.documents)
        case .web: types.contains(.web)
        case .email: types.contains(.email)
        case .media: types.contains(.media)
        case .other: false
        }
    }
}
