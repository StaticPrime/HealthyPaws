import Foundation

// How PuggleSoft's apps ask each other things, on one Mac and nowhere else. GuardDog and PMail ask HealthyPaws to check
// a file or a program; HealthyPaws asks GuardDog what a program has been doing, and has it cut off from the internet.
// This needs nothing but Foundation: each app that uses it keeps a copy of this one file.
//
// Everything crosses as JSON, so one side can learn something new without the other being updated. Each end takes the
// other's word only once macOS has checked its code signature.
//
// A sandboxed app also needs the com.apple.security.temporary-exception.mach-lookup.global-name entitlement, naming
// `PuggleLink.healthyPaws`, before it can reach HealthyPaws.

public nonisolated enum PuggleLink {
    /// The team that signs PuggleSoft's apps.
    public static let team = "PNQZ3UU9R9"

    /// The names the two services are found by.
    public static let healthyPaws = "com.pugglesoft.HealthyPaws.Link"
    public static let guardDog = "com.pugglesoft.GuardDog.Link"

    // The identifiers the apps are signed with.
    public static let healthyPawsApp = "com.pugglesoft.HealthyPaws"
    public static let healthyPawsHelper = "com.pugglesoft.HealthyPaws.Helper"
    public static let healthyPawsTool = "com.pugglesoft.HealthyPaws.cli"
    public static let guardDogApp = "com.pugglesoft.GuardDog"
    public static let guardDogHelper = "com.pugglesoft.GuardDog.Helper"
    public static let pMailApp = "com.pugglesoft.PMail"

    /// Who HealthyPaws listens to, and who it takes for GuardDog.
    public static let healthyPawsCallers = [guardDogApp, guardDogHelper, pMailApp, healthyPawsTool]
    public static let guardDogServers = [guardDogApp, guardDogHelper]

    /// What a code signature must say to be one of these apps, signed by `team`.
    public static func requirement(_ identifiers: [String], team: String = team) -> String {
        let names = identifiers.map { "identifier \"\($0)\"" }.joined(separator: " or ")
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and (\(names))"
    }

    public static func encode(_ value: some Encodable) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - Asking HealthyPaws

/// What HealthyPaws Helper answers, at `PuggleLink.healthyPaws`.
@objc(PuggleHealthyPawsLink) public nonisolated protocol HealthyPawsLink {
    /// Replies with a `HealthyPawsStatus`.
    func status(reply: @escaping @Sendable (Data) -> Void)
    /// Checks one open file with every definition type. `request` is a `ScanFileRequest`; replies with a `LinkVerdict`.
    func scanFile(_ file: FileHandle, request: Data, reply: @escaping @Sendable (Data) -> Void)
    /// Checks a program and what starts it, and keeps what was seen of it. `request` is a `ReportRequest`; replies with
    /// a `LinkVerdict`.
    func report(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
    /// Moves to the Dog House the file a `scanFile` found a threat in. `request` is a `MoveRequest`; replies with a
    /// `LinkAnswer`.
    func moveToDogHouse(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
}

public nonisolated enum LinkCaller: String, Codable, Sendable, CaseIterable {
    case guardDog, pMail
    /// The `healthypaws` command.
    case tool

    public var name: String {
        switch self {
        case .guardDog: "GuardDog"
        case .pMail: "PMail"
        case .tool: "The healthypaws command"
        }
    }
}

public nonisolated struct HealthyPawsStatus: Codable, Sendable, Equatable {
    public var version: String
    public var protectionOn: Bool
    /// Whether it has virus definitions to check with yet.
    public var isReady: Bool
    /// When Cisco built the definitions it has, and when it last asked for newer ones.
    public var definitionsDate: Date?
    public var definitionsCheckedAt: Date?
    public var fullDiskAccess: Bool

    public init(version: String, protectionOn: Bool, isReady: Bool, definitionsDate: Date? = nil,
                definitionsCheckedAt: Date? = nil, fullDiskAccess: Bool = false) {
        self.version = version
        self.protectionOn = protectionOn
        self.isReady = isReady
        self.definitionsDate = definitionsDate
        self.definitionsCheckedAt = definitionsCheckedAt
        self.fullDiskAccess = fullDiskAccess
    }
}

public nonisolated struct ScanFileRequest: Codable, Sendable, Equatable {
    /// The file's name, which can say what kind of file it is.
    public var name: String
    public var caller: LinkCaller

    public init(name: String, caller: LinkCaller) {
        self.name = name
        self.caller = caller
    }
}

/// Something about a program that made the caller worried.
public nonisolated struct LinkEvidence: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// It reached a place on a blocklist.
        case blocklisted
        case other

        public init(from decoder: Decoder) throws {
            // A kind added since this copy was made is still worth keeping.
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    public var kind: Kind
    /// The host it reached, or a short plain sentence about what was seen.
    public var detail: String
    public var date: Date

    public init(kind: Kind, detail: String, date: Date = Date()) {
        self.kind = kind
        self.detail = detail
        self.date = date
    }
}

public nonisolated struct ReportRequest: Codable, Sendable, Equatable {
    /// The program's path.
    public var path: String
    public var evidence: [LinkEvidence]
    public var caller: LinkCaller

    public init(path: String, evidence: [LinkEvidence], caller: LinkCaller) {
        self.path = path
        self.evidence = evidence
        self.caller = caller
    }
}

public nonisolated struct LinkThreat: Codable, Sendable, Equatable {
    /// The definition or rule that matched.
    public var name: String
    /// What it's a threat to, as HealthyPaws calls its definition types: mac, windows, documents and so on.
    public var type: String
    /// A definite match, rather than something that only looks suspicious.
    public var isCertain: Bool
    /// One line, in plain words.
    public var reason: String
    public var path: String?

    public init(name: String, type: String, isCertain: Bool, reason: String, path: String? = nil) {
        self.name = name
        self.type = type
        self.isCertain = isCertain
        self.reason = reason
        self.path = path
    }
}

public nonisolated struct LinkVerdict: Codable, Sendable, Equatable {
    public enum Result: String, Codable, Sendable {
        case clean, suspicious, threat
        /// Nothing could be checked: see `error`.
        case failed
    }

    /// Names this check to `moveToDogHouse`.
    public var id: UUID
    public var result: Result
    public var threats: [LinkThreat]
    /// How many files were checked.
    public var checked: Int
    public var error: String?
    /// Whether `moveToDogHouse` can take what was found.
    public var canMove: Bool

    public init(id: UUID = UUID(), result: Result, threats: [LinkThreat] = [], checked: Int = 0, error: String? = nil,
                canMove: Bool = false) {
        self.id = id
        self.result = result
        self.threats = threats
        self.checked = checked
        self.error = error
        self.canMove = canMove
    }
}

public nonisolated struct MoveRequest: Codable, Sendable, Equatable {
    /// The `LinkVerdict`'s.
    public var id: UUID
    public init(id: UUID) { self.id = id }
}

/// Whether something was done.
public nonisolated struct LinkAnswer: Codable, Sendable, Equatable {
    /// Why not, in words to show; nil when it was.
    public var error: String?
    public init(error: String? = nil) { self.error = error }
}

/// A line to HealthyPaws, for GuardDog, PMail and the `healthypaws` command. Asking opens HealthyPaws Helper if it
/// isn't running.
public nonisolated final class HealthyPawsClient: @unchecked Sendable {
    public struct Unreachable: LocalizedError {
        /// What macOS said.
        public var cause: String?
        public var errorDescription: String? { "HealthyPaws is off. Open HealthyPaws to turn it on." }
    }

    private let connection: NSXPCConnection

    public init(team: String = PuggleLink.team) {
        connection = NSXPCConnection(machServiceName: PuggleLink.healthyPaws)
        connection.setCodeSigningRequirement(PuggleLink.requirement([PuggleLink.healthyPawsHelper], team: team))
        connection.remoteObjectInterface = NSXPCInterface(with: HealthyPawsLink.self)
        connection.resume()
    }

    deinit { connection.invalidate() }

    public func status() async throws -> HealthyPawsStatus {
        try await ask { $0.status(reply: $1) }
    }

    /// Has an open file checked. It's read, never changed.
    public func scan(_ file: FileHandle, name: String, caller: LinkCaller) async throws -> LinkVerdict {
        let request = PuggleLink.encode(ScanFileRequest(name: name, caller: caller))
        return try await ask { $0.scanFile(file, request: request, reply: $1) }
    }

    public func report(_ report: ReportRequest) async throws -> LinkVerdict {
        let request = PuggleLink.encode(report)
        return try await ask { $0.report(request, reply: $1) }
    }

    public func moveToDogHouse(_ id: UUID) async throws -> LinkAnswer {
        let request = PuggleLink.encode(MoveRequest(id: id))
        return try await ask { $0.moveToDogHouse(request, reply: $1) }
    }

    private func ask<Reply: Decodable & Sendable>(
        _ message: (HealthyPawsLink, @escaping @Sendable (Data) -> Void) -> Void) async throws -> Reply {
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            // XPC calls exactly one of the two.
            let proxy = connection.remoteObjectProxyWithErrorHandler {
                continuation.resume(throwing: Unreachable(cause: $0.localizedDescription))
            }
            guard let service = proxy as? HealthyPawsLink else { return continuation.resume(throwing: Unreachable()) }
            message(service) { continuation.resume(returning: $0) }
        }
        guard let reply = PuggleLink.decode(Reply.self, from: data) else {
            throw Unreachable(cause: "The answer wasn’t understood.")
        }
        return reply
    }
}

// MARK: - Asking GuardDog

/// What HealthyPaws asks GuardDog, at `PuggleLink.guardDog`. GuardDog answers HealthyPaws Helper only. After `watch`,
/// GuardDog tells what it sees with `HealthyPawsLink.report`.
@objc(PuggleGuardDogLink) public nonisolated protocol GuardDogLink {
    /// Replies with a `GuardDogStatus`.
    func status(reply: @escaping @Sendable (Data) -> Void)
    /// `request` is a `ProgramRequest`; replies with a `NetworkSummary`.
    func networkSummary(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
    /// `request` is a `WatchRequest`; replies with a `LinkAnswer`.
    func watch(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
    /// Adds a rule that denies the program every connection. `request` is a `BlockRequest`; replies with a `LinkAnswer`.
    func block(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
}

public nonisolated struct GuardDogStatus: Codable, Sendable, Equatable {
    public var version: String
    public init(version: String) { self.version = version }
}

public nonisolated struct ProgramRequest: Codable, Sendable, Equatable {
    /// A program's path, or an app's, which stands for the programs in it.
    public var path: String
    public init(path: String) { self.path = path }
}

/// What GuardDog has seen a program do on the network.
public nonisolated struct NetworkSummary: Codable, Sendable, Equatable {
    public struct Destination: Codable, Sendable, Equatable {
        public var host: String
        public var lastSeen: Date
        public var connections: Int
        public var isBlocklisted: Bool

        public init(host: String, lastSeen: Date, connections: Int = 1, isBlocklisted: Bool = false) {
            self.host = host
            self.lastSeen = lastSeen
            self.connections = connections
            self.isBlocklisted = isBlocklisted
        }
    }

    /// When GuardDog first saw the program; nil when it never has.
    public var firstSeen: Date?
    public var destinations: [Destination]

    public init(firstSeen: Date? = nil, destinations: [Destination] = []) {
        self.firstSeen = firstSeen
        self.destinations = destinations
    }
}

public nonisolated struct WatchRequest: Codable, Sendable, Equatable {
    public var path: String
    public var until: Date

    public init(path: String, until: Date) {
        self.path = path
        self.until = until
    }
}

public nonisolated struct BlockRequest: Codable, Sendable, Equatable {
    public var path: String
    /// Why, for the rule's note.
    public var reason: String

    public init(path: String, reason: String) {
        self.path = path
        self.reason = reason
    }
}
