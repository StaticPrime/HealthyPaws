import Foundation

// What the Helper asks of the rule engine, which has no access to files or the network: it's given the rules as text and
// the files already open.

@objc(PawsEngineService) public protocol EngineService {
    /// Compiles the rules, one namespace for each file name. Replies with an `EngineCompileReply`.
    func compile(_ sources: [String: String], reply: @escaping @Sendable (Data) -> Void)
    /// Checks one open file against the compiled rules. Replies with an `EngineScanReply`.
    func scan(_ file: FileHandle, reply: @escaping @Sendable (Data) -> Void)
}

public struct EngineCompileReply: Codable, Sendable {
    public var rules: Int
    public var error: String?

    public init(rules: Int = 0, error: String? = nil) {
        self.rules = rules
        self.error = error
    }
}

public struct EngineScanReply: Codable, Sendable, Equatable {
    public struct Match: Codable, Sendable, Equatable {
        public var rule: String
        /// What the rule calls what it finds, when it says.
        public var description: String?

        public init(rule: String, description: String? = nil) {
            self.rule = rule
            self.description = description
        }
    }

    public var matches: [Match]
    public var error: String?

    public init(matches: [Match] = [], error: String? = nil) {
        self.matches = matches
        self.error = error
    }
}
