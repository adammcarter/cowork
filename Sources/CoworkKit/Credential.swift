import Foundation

/// A pointer to a secret, never the secret.
///
/// ADR 006 clause 1: configuration stores references and only reviewed
/// reference forms are accepted. A literal secret in a config file is refused
/// rather than used — because a config file is copied, diffed, pasted into
/// issues and committed, and a secret that has been in one is already spent.
public struct CredentialReference: Equatable, Sendable {
    /// The only form there is today. Written out rather than assumed, so
    /// adding another is a decision somebody makes on purpose.
    public enum Form: String, Equatable, Sendable {
        case environment = "env"
    }

    public let form: Form
    /// What to look under. For `env`, the variable's name.
    public let name: String

    /// Read a reference as configuration writes it: `env:ANTHROPIC_API_KEY`.
    /// Anything that is not a recognised form is refused, which is what stops
    /// a bare value being mistaken for a pointer to one.
    public init?(configValue: String) {
        let parts = configValue.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let form = Form(rawValue: String(parts[0])),
              !parts[1].isEmpty
        else { return nil }
        self.form = form
        name = String(parts[1])
    }

    public init(form: Form, name: String) {
        self.form = form
        self.name = name
    }
}

/// Where a credential's value is looked up when the moment comes.
///
/// A seam, because resolution is I/O — and because the test for "a missing
/// credential stops the dispatch" must not depend on the machine it runs on.
public protocol Credentials: Sendable {
    func value(of reference: CredentialReference) -> String?
}

/// The real one: the process environment cowork started with.
public struct EnvironmentCredentials: Credentials {
    private let environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    public func value(of reference: CredentialReference) -> String? {
        guard let value = environment[reference.name], !value.isEmpty else { return nil }
        // An empty variable is a variable somebody meant to set and did not.
        // Treating it as a credential sends an empty bearer token and blames
        // the provider for rejecting it.
        return value
    }
}
