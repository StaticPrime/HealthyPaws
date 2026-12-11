import Foundation
import Security

/// Who signed a program or an app, and whether it's still as they signed it.
public struct CodeSignature: Codable, Sendable, Equatable {
    public enum Signer: String, Codable, Sendable {
        case apple, appStore, developerID, development, adHoc, unsigned
        /// Changed since it was signed.
        case broken
        /// The certificate it was signed with has been withdrawn.
        case revoked
        /// Nothing is there.
        case missing
        /// It's there, but only an administrator may read it, so nothing can be said of it.
        case unreadable
    }

    public var signer: Signer
    public var team: String?
    /// The developer, as their certificate names them.
    public var developer: String?
    /// Apple has looked it over and found nothing wrong (notarisation).
    public var notarised: Bool

    public init(_ signer: Signer, team: String? = nil, developer: String? = nil, notarised: Bool = false) {
        self.signer = signer
        self.team = team
        self.developer = developer
        self.notarised = notarised
    }

    /// From Apple, the App Store, or a developer Apple knows and has checked.
    public var isVerified: Bool {
        signer == .apple || signer == .appStore || signer == .developerID && notarised
    }

    public var title: String {
        switch signer {
        case .apple: "Apple"
        case .appStore: "App Store"
        case .developerID: notarised ? "Notarised" : "Developer ID"
        case .development: "Developer build"
        case .adHoc: "No developer"
        case .unsigned: "Unsigned"
        case .broken: "Changed"
        case .revoked: "Revoked"
        case .missing: "Missing"
        case .unreadable: "Can’t be read"
        }
    }

    /// `kSecCSEnforceRevocationChecks`, and what a withdrawn certificate fails with.
    private static let enforceRevocation: UInt32 = 1 << 30
    private static let revokedErrors: Set<OSStatus> = [errSecCertificateRevoked, -2_147_409_652]

    /// The failures that mean what's there isn't what was signed. Others, such as an old way of sealing, don't.
    private static let changedErrors: Set<OSStatus> = [errSecCSSignatureFailed, errSecCSStaticCodeChanged,
                                                       errSecCSBadResource, errSecCSResourcesNotSealed,
                                                       errSecCSResourcesNotFound, errSecCSUnsealedAppRoot,
                                                       errSecCSUnsealedFrameworkRoot]

    // Certificates are told apart by the fields Apple puts in them, never by their names, which Apple changes.
    private static let requirements: [(Signer, String)] = [
        (.apple, "anchor apple"),
        (.appStore, "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists"),
        (.developerID, "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"),
        (.development, "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.1] exists"),
    ]

    /// Reads a signature. `thorough` reads everything an app holds, which finds any file changed since it was signed,
    /// and takes seconds for a large one; without it, the signature and the program itself are checked.
    public static func read(_ path: String, thorough: Bool = false) -> CodeSignature {
        guard FileManager.default.fileExists(atPath: path) else { return CodeSignature(.missing) }
        // Without this, what can't be opened would pass for unsigned.
        guard access(path, R_OK) == 0 else { return CodeSignature(.unreadable) }
        var found: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &found) == errSecSuccess,
              let code = found else { return CodeSignature(.unsigned) }
        let quick = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        let flags = thorough ? SecCSFlags() : quick
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        if status == errSecCSUnsigned { return CodeSignature(.unsigned) }
        if changedErrors.contains(status) { return CodeSignature(.broken) }

        var information: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        let values = information as? [String: Any] ?? [:]
        let options = (values[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if options & SecCodeSignatureFlags.adhoc.rawValue != 0 { return CodeSignature(.adHoc) }
        let team = values[kSecCodeInfoTeamIdentifier as String] as? String
        let certificate = (values[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first
        let developer = certificate.flatMap { SecCertificateCopySubjectSummary($0) as String? }.map(developerName)
        let withdrawn = CodeSignature(.revoked, team: team, developer: developer)
        // Once macOS knows a certificate was withdrawn, every check fails with that.
        if revokedErrors.contains(status) { return withdrawn }

        func meets(_ text: String) -> Bool {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return false }
            // Who signed it is asked of the signature alone: a file in the app that can't be read says nothing of that.
            return SecStaticCodeCheckValidity(code, quick, requirement) == errSecSuccess
        }
        guard let signer = requirements.first(where: { meets($0.1) })?.0 else {
            // No certificate Apple knows of; or it couldn't be checked at all, which says nothing against it.
            let plain = SecStaticCodeCheckValidity(code, quick, nil)
            if revokedErrors.contains(plain) { return withdrawn }
            return CodeSignature(plain == errSecSuccess ? .adHoc : .unreadable)
        }
        if signer == .developerID || signer == .development {
            // macOS doesn't look for a withdrawn certificate unless told to, and may ask Apple.
            let revocation = SecCSFlags(rawValue: kSecCSDoNotValidateResources | enforceRevocation)
            if revokedErrors.contains(SecStaticCodeCheckValidity(code, revocation, nil)) { return withdrawn }
        }
        return CodeSignature(signer, team: team, developer: signer == .apple ? nil : developer,
                             notarised: signer == .developerID && meets("notarized"))
    }

    /// "Developer ID Application: Name (TEAM)" is Name.
    static func developerName(_ subject: String) -> String {
        var name = subject
        if let colon = name.range(of: ": ") { name = String(name[colon.upperBound...]) }
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) { name = String(name[..<open.lowerBound]) }
        return name
    }
}
