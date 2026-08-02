import Foundation

/// The immutable snapshot of configuration one server run is born with
/// (ADR 005). Loaded once; nothing rereads the file after this.
public struct Configuration: Decodable, Sendable {
    public struct Backend: Decodable, Sendable {
        public let command: [String]

        public init(command: [String]) {
            self.command = command
        }
    }

    public let backends: [String: Backend]

    public init(backends: [String: Backend]) {
        self.backends = backends
    }

    public static func load(contentsOf path: String) throws -> Configuration {
        try JSONDecoder().decode(
            Configuration.self,
            from: Data(contentsOf: URL(fileURLWithPath: path))
        )
    }
}
