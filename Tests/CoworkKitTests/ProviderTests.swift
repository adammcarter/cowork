@testable import CoworkKit
import Foundation
import Testing

/// An endpoint provider: a host, a dialect, and a pointer to a credential.
///
/// The pointer is the point. ADR 006 clause 1: configuration stores references,
/// never values — a literal secret in a config file is refused rather than
/// used. Clause 3: the value is resolved at the last responsible moment, and
/// clause 9: a missing credential is a different observation from a provider
/// rejecting one.
@Suite
struct ProviderTests {

    // MARK: The row itself

    @Test func `reads a provider's host, dialect and resource path`() {
        // [provider.anthropic], as the real file writes it.
        let provider = Provider(baseURL: "https://api.anthropic.com", dialect: .anthropic,
                                chatPath: "v1/messages",
                                credential: CredentialReference(configValue: "env:ANTHROPIC_API_KEY"))

        #expect(provider.baseURL == "https://api.anthropic.com")
        #expect(provider.dialect == .anthropic)
        #expect(provider.chatPath == "v1/messages")
    }

    /// This is `Provider.init`'s own Swift default and NOT the configuration
    /// reader's. The two are independent, and the distinction is load-bearing:
    /// the reader once had a default of its own, and ADR 008 clause 8 forbids it
    /// — *"cowork never falls back to an OpenAI-compatible shape merely because
    /// no recognised dialect was supplied"*. A written row that names no `kind`
    /// is now refused at load, and
    /// `AProviderNamesItsDialectOrItIsRefusedTests` owns that rule.
    ///
    /// What survives here is a convenience for constructing a provider in Swift,
    /// where the caller is code rather than a file. Kept because the tests below
    /// are about credentials and would be noisier for naming a dialect they do
    /// not care about — and it is reachable from no configuration path.
    @Test func `constructing one in Swift without a dialect gives the openai-compatible shape`() {
        #expect(Provider(baseURL: "http://127.0.0.1:8062").dialect == .openAICompatible,
                "the init default — not what a file that omits `kind` receives, which is a refusal")
    }

    @Test func `a dialect brings its own default resource path`() {
        #expect(Provider(baseURL: "http://x").chatPath == "v1/chat/completions")
    }

    @Test func `a declared path wins over the dialect's default`() {
        let provider = Provider(baseURL: "http://x", dialect: .openAICompatible,
                                chatPath: "custom/completions")

        #expect(provider.chatPath == "custom/completions")
    }

    @Test func `the anthropic shape has no default path of its own`() {
        // Deliberate: the default belongs to the OpenAI shape, so a row on this
        // dialect that omits the path would address the wrong resource. Better
        // to have none and say so than to hand it somebody else's.
        #expect(Provider(baseURL: "https://api.anthropic.com", dialect: .anthropic)
            .chatPath == nil)
    }

    @Test(arguments: ["", "openai", "OPENAI_COMPATIBLE", "anthropic_messages", "gpt"])
    func `an unknown dialect is refused by name`(named: String) {
        #expect(Provider.Dialect(configValue: named) == nil,
                "a row never silently receives a shape it did not ask for")
    }

    // MARK: Credentials are references — ADR 006 clauses 1 and 2

    @Test func `reads a credential reference without resolving it`() {
        let reference = CredentialReference(configValue: "env:ANTHROPIC_API_KEY")

        #expect(reference?.form == .environment)
        #expect(reference?.name == "ANTHROPIC_API_KEY")
    }

    @Test func `a provider needing no credential declares none`() {
        // The real [provider.local] row: a local server with no auth needs
        // none, and a row naming one it does not need is a secret travelling
        // for no reason.
        #expect(Provider(baseURL: "http://127.0.0.1:8062").credential == nil)
    }

    @Test(arguments: [
        "sk-ant-api03-realsecretvalue", "hunter2", "Bearer abc123", "", ":", "env:",
    ])
    func `refuses a literal secret where a reference belongs`(value: String) {
        // The whole of clause 1. A config file is copied, diffed, pasted into
        // issues and committed; a secret that has been in one is already spent.
        #expect(CredentialReference(configValue: value) == nil)
    }

    @Test(arguments: ["file:/etc/secret", "keychain:cowork", "vault:prod/key", "ENV:NAME"])
    func `refuses a reference form it does not recognise`(value: String) {
        // Only reviewed forms. A new one is a decision somebody makes on
        // purpose, not a string that happens to parse.
        #expect(CredentialReference(configValue: value) == nil)
    }

    // MARK: Resolving, at the last responsible moment — clauses 3 and 9

    @Test func `resolves a reference to the value the environment holds`() throws {
        let provider = Provider(baseURL: "https://api.anthropic.com", dialect: .anthropic,
                                chatPath: "v1/messages",
                                credential: CredentialReference(form: .environment, name: "KEY"))
        let credentials = EnvironmentCredentials(environment: ["KEY": "the-secret"])

        #expect(try provider.resolvedCredential(from: credentials) == "the-secret")
    }

    @Test func `a missing credential is refused before anything is sent`() {
        let reference = CredentialReference(form: .environment, name: "NEVER_SET")
        let provider = Provider(baseURL: "http://x", credential: reference)

        #expect(throws: Provider.Unusable.credentialMissing(reference: reference)) {
            try provider.resolvedCredential(from: EnvironmentCredentials(environment: [:]))
        }
    }

    @Test func `a missing credential is a different answer from a rejected one`() {
        // ADR 006 clause 9. "You never set this" and "the provider said no"
        // need different fixes, so they must not arrive as one fact — and a
        // missing one is refused here, before any request exists to be
        // rejected.
        let reference = CredentialReference(form: .environment, name: "NEVER_SET")
        let provider = Provider(baseURL: "http://x", credential: reference)

        let refusal = #expect(throws: Provider.Unusable.self) {
            try provider.resolvedCredential(from: EnvironmentCredentials(environment: [:]))
        }

        #expect(refusal == .credentialMissing(reference: reference))
    }

    @Test func `an empty environment variable is missing, not a credential`() {
        // Otherwise cowork sends an empty bearer token and blames the provider
        // for rejecting it.
        let reference = CredentialReference(form: .environment, name: "KEY")
        let provider = Provider(baseURL: "http://x", credential: reference)

        #expect(throws: Provider.Unusable.credentialMissing(reference: reference)) {
            try provider.resolvedCredential(from: EnvironmentCredentials(environment: ["KEY": ""]))
        }
    }

    @Test func `a provider with no credential resolves to none, not a failure`() throws {
        let provider = Provider(baseURL: "http://127.0.0.1:8062")

        #expect(try provider.resolvedCredential(from: EnvironmentCredentials(environment: [:]))
            == nil)
    }

    // MARK: Where a secret may and may not go — clauses 4, 7 and 10

    @Test func `a resolved credential never appears in the provider's description`() throws {
        let provider = Provider(baseURL: "http://x",
                                credential: CredentialReference(form: .environment, name: "KEY"))
        let credentials = EnvironmentCredentials(environment: ["KEY": "the-secret"])

        _ = try provider.resolvedCredential(from: credentials)

        #expect(!"\(provider)".contains("the-secret"),
                "the provider holds a pointer; resolving one must not put the value into it")
    }

    @Test func `two providers sharing a reference each resolve their own`() throws {
        // ADR 006 clause 2: a reference is bound to the declaration that names
        // it. Nothing here carries a value between providers.
        let reference = CredentialReference(form: .environment, name: "KEY")
        let first = Provider(baseURL: "http://one", credential: reference)
        let second = Provider(baseURL: "http://two", credential: reference)

        let credentials = EnvironmentCredentials(environment: ["KEY": "shared"])

        #expect(try first.resolvedCredential(from: credentials) == "shared")
        #expect(try second.resolvedCredential(from: credentials) == "shared")
        #expect(first.credential == second.credential)
    }
}
