//: @use-case:dispatch.configuration.a_secret_written_into_a_rows_environment_is_refused_by_name
@testable import CoworkKit
import Foundation
import Testing

/// ADR 006 clause 1, applied to the one door that was still open.
///
/// Cowork already refuses a literal secret written under a row's `credential`
/// key (`credentialNotAReference`) and a secret smuggled into a provider's URL
/// (`urlCarriesASecret`). It accepted, silently and in full, a secret written
/// into a row's own environment table:
///
/// ```
///   credential = "sk-…"                    REFUSED, since ADR 006 clause 1
///   base_url   = "https://u:sk-…@host/v1"  REFUSED, since the URL rule
///   [cli.cursor.env]
///   CURSOR_API_KEY = "crsr-…"              LOADED, stored, and handed to the worker
/// ```
///
/// Measured on 2026-09-02 in a live `~/.cowork/config.toml`: the third line was
/// there, in plaintext, and cowork loaded it without comment. The reasoning in
/// `Credential.swift` does not ask which key the secret was written under — a
/// config file is copied, diffed, pasted into issues and committed, and a
/// secret that has been in one is already spent.
///
/// ```
///   THE FUNNEL   the `[cli.*.env]` loop in `Configuration.cli(named:from:)` —
///                every row's environment table passes through it
///   THE MOMENT   LOAD, not spawn. ADR 005 clause 2: a configuration error is a
///                reason to refuse service, not something to meet on the first
///                dispatch
///   THE SHAPE    on the NAME, never on the value. A rule that judged entropy
///                or length would refuse an innocent setting on a bad day and
///                pass a short key on a good one, and a user could predict
///                neither
/// ```
///
/// **The must-load arms below carry more weight than the refusals.** Every name
/// in them is one a real row sets, and four of them are in the owner's live
/// configuration. A false positive here does not leak anything — it takes a
/// working machine away.
@Suite
struct ASecretWrittenIntoARowsEnvironmentIsRefusedTests {

    /// The obvious fake, in the idiom the URL suite already uses. A fixture
    /// that looks like a real key is one somebody eventually pastes somewhere
    /// real.
    static let sentinel = "journey-literal-secret-value-not-a-real-key"

    /// The refusal, or `nil` where the file loaded. Typed throws means the
    /// `catch` binds a `Configuration.Invalid` and nothing else can arrive here.
    private func refusal(loading text: String) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(source: text)
            return nil
        } catch {
            return error
        }
    }

    /// One CLI row and nothing else, so a refusal can only have come from the
    /// environment table under test.
    private func oneRow(named row: String = "x", environment entries: String) -> String {
        """
        [cli.\(row)]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"

        [cli.\(row).env]
        \(entries)
        """
    }

    // MARK: 1 · A name that says it carries a secret stops the file

    /// Environment variable names are the shape being matched, so the arms are
    /// the shapes real ones take: the bare word, the vendor-prefixed word, and
    /// the two-word endings that a whole-name rule written for URL query
    /// parameters would miss.
    @Test(arguments: [
        "API_KEY",                  // the bare one
        "CURSOR_API_KEY",           // the one measured in the live file
        "ANTHROPIC_AUTH_TOKEN",
        "OPENAI_TOKEN",
        "FOO_SECRET",
        "DB_PASSWORD",
        "LEGACY_PASSWD",
        "SERVICE_CREDENTIAL",
        "AWS_SECRET_ACCESS_KEY",
        "TOKEN",
        "cursor_api_key",           // lower case is the same name
        "Cursor_Api_Key",           // and so is mixed
        "x-api-key",                // a header spelling, written as a key
        "FOO_KEY",                  // see `a bare key ending is refused too`
    ])
    func `a row's environment table refuses a key name that says it is a secret`(
        _ name: String
    ) {
        let refused = refusal(loading: oneRow(environment: #"\#(name) = "\#(Self.sentinel)""#))
        #expect(refused != nil, "\(name) says it carries a secret and the file loaded anyway")
    }

    /// The deviation, pinned as a decision rather than left as an accident.
    /// `key` is in the shared vocabulary as a whole name because a URL's
    /// `?key=` is a credential, and the vocabulary is shared rather than
    /// copied — so a row's `FOO_KEY` is refused as well. That is the strict
    /// side of the owner's rule and no name in his live configuration is
    /// touched by it.
    @Test func `a bare key ending is refused too`() {
        #expect(refusal(loading: oneRow(environment: #"SIGNING_KEY = "\#(Self.sentinel)""#)) != nil)
    }

    // MARK: 2 · The names a real row sets must all still load

    /// Four of these are in the owner's live configuration and the rest are the
    /// near misses a substring or an any-position rule gets wrong. `SSH_AUTH_SOCK`
    /// is the one that matters most: `auth` is a credential name and this is a
    /// socket path, so only a rule that reads the END of the name survives it.
    @Test(arguments: [
        "GROK_CLAUDE_MCPS_ENABLED",     // live
        "OPENCODE_MODEL",               // live
        "CODEX_HOME",                   // live
        "XDG_CONFIG_HOME",              // live
        "SSH_AUTH_SOCK",                // `auth` in the middle; a socket at the end
        "CLAUDE_CODE_MAX_OUTPUT_TOKENS", // `tokens` is not `token`
        "GITHUB_TOKEN_FILE",            // a path to a secret is not a secret
        "SSH_KEY_PATH",
        "AWS_ACCESS_KEY_ID",            // an identifier, and public by design
        "KEYWORD",
        "AUTHOR",
        "TOKENIZER",
        "NO_COLOR",
        "TERM",
    ])
    func `an ordinary setting still loads`(_ name: String) throws {
        let configuration = try Configuration.read(
            source: oneRow(environment: #"\#(name) = "ordinary""#))
        #expect(configuration.backends["x"]?.environment[name] == "ordinary",
                "\(name) is an ordinary setting and a false positive costs a working row")
    }

    // MARK: 3 · What the refusal says

    /// A refusal that names the fault and not the fix sends the reader hunting.
    /// The two keys are the whole point: they are the route that works, and the
    /// person reading this refusal has just been told the route they took does
    /// not.
    @Test func `the refusal names the row, the key and the pair to use instead`() throws {
        let refused = try #require(
            refusal(loading: oneRow(named: "cursor",
                                    environment: #"CURSOR_API_KEY = "\#(Self.sentinel)""#)))
        let said = String(describing: refused)

        // The quotes arrive escaped, because what a user sees is the refusal
        // interpolated by `main.swift` and a nested string reflects that way.
        // Pinned as it is rather than as it would read best: this is the line.
        #expect(said.contains("cli.cursor.env"), "the row and table to open: \(said)")
        #expect(said.contains("CURSOR_API_KEY"), "the key to remove: \(said)")
        #expect(said.contains(#"credential = \"env:CURSOR_API_KEY\""#),
                "where cowork should READ the secret: \(said)")
        #expect(said.contains(#"credential_env = \"CURSOR_API_KEY\""#),
                "which variable the worker should receive it in: \(said)")
        #expect(said.contains(".env"), "where the value belongs: \(said)")
    }

    /// ADR 006 clause 4: a diagnostic is a sink a secret may not enter. The
    /// refusal travels; the bytes never do.
    @Test func `the refusal never repeats the secret`() throws {
        let refused = try #require(
            refusal(loading: oneRow(environment: #"API_KEY = "\#(Self.sentinel)""#)))
        #expect(!String(describing: refused).contains(Self.sentinel))
    }

    // MARK: 4 · The route that works must keep working

    /// The positive path, and the reason the refusal cannot be satisfied by
    /// breaking the good route: `credential_env` NAMES a credential-shaped
    /// variable on purpose. A rule that refused credential-shaped names
    /// everywhere would refuse the fix it recommends.
    @Test func `the credential pair naming the same variable still loads`() throws {
        let configuration = try Configuration.read(source: """
        [cli.cursor]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"
        credential = "env:CURSOR_API_KEY"
        credential_env = "CURSOR_API_KEY"
        """)

        let row = try #require(configuration.backends["cursor"])
        #expect(row.credential == CredentialReference(form: .environment, name: "CURSOR_API_KEY"))
        #expect(row.credentialEnvironmentKey == "CURSOR_API_KEY")
        #expect(row.environment.isEmpty, "the secret is not in the file at all")
    }

    /// A row may still declare both — an ordinary setting in `env` and the
    /// credential pair beside it — and the reader keeps them apart.
    @Test func `an ordinary setting and the credential pair live side by side`() throws {
        let configuration = try Configuration.read(source: """
        [cli.cursor]
        executable = "/bin/sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"
        credential = "env:CURSOR_API_KEY"
        credential_env = "CURSOR_API_KEY"

        [cli.cursor.env]
        OPENCODE_MODEL = "some-model"
        """)

        let row = try #require(configuration.backends["cursor"])
        #expect(row.environment == ["OPENCODE_MODEL": "some-model"])
        #expect(row.credentialEnvironmentKey == "CURSOR_API_KEY")
    }

    // MARK: 5 · Which refusal arrives, when a key earns two

    /// A protected key keeps its own refusal. `PATH` is not credential-shaped,
    /// so this is the guard that the new rule was added BESIDE the old one and
    /// not in front of it.
    @Test func `a protected key still gets the protected refusal`() {
        #expect(refusal(loading: oneRow(environment: #"PATH = "/nowhere""#))
                == .protectedEnvironmentKey(table: "cli.x.env", key: "PATH"))
    }

    /// A secret written as a number is still a secret written into the file.
    /// Reported as one, rather than as the wrong type — a user told "that
    /// should be a string" quotes it and tries again.
    @Test func `a credential-shaped key is a secret before it is the wrong type`() throws {
        let refused = try #require(refusal(loading: oneRow(environment: "API_KEY = 12345")))
        #expect(String(describing: refused).contains("credential_env"),
                "the wrong-type refusal would not mention the fix: \(String(describing: refused))")
    }
}
//: @use-case:end dispatch.configuration.a_secret_written_into_a_rows_environment_is_refused_by_name
