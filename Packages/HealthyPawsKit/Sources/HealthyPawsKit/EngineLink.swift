import Foundation
import PawsWire

// What the Helper asks of the rule engine, which has no access to files or the network: it's given the rules as text and
// the files already open.

@objc(PawsEngineService) public protocol EngineService {
    /// Compiles the rules in `sources`, JSON of each namespace's sources in order; one that doesn't compile is left out
    /// alone. Replies with an `EngineCompileReply`.
    func compile(_ sources: Data, reply: @escaping @Sendable (Data) -> Void)
    /// Checks one open file against the compiled rules. Replies with an `EngineScanReply`.
    func scan(_ file: FileHandle, reply: @escaping @Sendable (Data) -> Void)
}

public struct EngineCompileReply: Codable, Sendable {
    public var rules: Int
    /// How many of them are community rules.
    public var community: Int
    public var error: String?

    public init(rules: Int = 0, community: Int = 0, error: String? = nil) {
        self.rules = rules
        self.community = community
        self.error = error
    }
}

public struct EngineScanReply: Codable, Sendable, Equatable {
    public struct Match: Codable, Sendable, Equatable {
        public var rule: String
        /// What the rule calls what it finds, when it says.
        public var description: String?
        /// The namespace the rule is in, which says where it came from.
        public var space: String?
        /// Who wrote it, when it says.
        public var author: String?
        /// The name it gives the threat, when that differs from its own.
        public var title: String?

        public var isCommunity: Bool { space?.hasPrefix(CommunityRules.space) == true }

        public init(rule: String, description: String? = nil, space: String? = nil, author: String? = nil,
                    title: String? = nil) {
            self.rule = rule
            self.description = description
            self.space = space
            self.author = author
            self.title = title
        }
    }

    public var matches: [Match]
    public var error: String?

    public init(matches: [Match] = [], error: String? = nil) {
        self.matches = matches
        self.error = error
    }
}
