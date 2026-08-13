@testable import CoworkKit
import Foundation
import Testing

/// ADR 008 clause 8, in as many words:
///
/// > *"Unknown dialects and keys fail closed. **Cowork never falls back to an
/// > OpenAI-compatible shape merely because no recognised dialect was
/// > supplied.** Request path, auth shape, discovery shape, and response parser
/// > are selected together by the dialect."*
///
/// And clause 1: *"A provider **names** a reviewed dialect, base URL, protocol
/// resource paths where required, optional credential reference, and discovery
/// settings."*
///
/// A row that supplied no `kind` was given `openai_compatible`, which is the
/// forbidden fallback stated exactly. **The four things the dialect selects
/// travel together**, so the substitution is never only about a name:
///
/// ```
///   [provider.anthropic]              what a defaulted row got
///   base_url = "https://api...."      ──────────────────────────
///   # kind forgotten                  request path  v1/chat/completions
///                                     auth shape    Bearer, not x-api-key
///                                     discovery     v1/models
///                                     parser        choices[], not content[]
/// ```
///
/// The failure that produces is not a refusal a user can act on: it is a
/// credential sent to the wrong header on the wrong path, and a provider error
/// blamed on the provider.
///
/// **Both directions are asserted.** An omitted `kind` must refuse; every
/// spelling that IS a reviewed dialect must still load unchanged. A fix that
/// bought clause 8 by refusing a row somebody wrote correctly would cost more
/// than the defect.
@Suite
struct AProviderNamesItsDialectOrItIsRefusedTests {

    /// The refusal, or `nil` where the file loaded.
    private func refusal(loading text: String) -> Configuration.Invalid? {
        do {
            _ = try Configuration.read(source: text)
            return nil
        } catch {
            return error
        }
    }

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(source: text)
    }

    // MARK: 1 · No dialect supplied is not a dialect

    @Test func `refuses a provider row that names no kind at all`() {
        #expect(refusal(loading: """
        [provider.x]
        base_url = "https://api.anthropic.com"
        """) != nil, """
        a provider naming no dialect loaded, and it was given the \
        OpenAI-compatible shape — which is the fallback ADR 008 clause 8 forbids \
        close to verbatim. Nothing about that row asked for that shape; a reader \
        supplied it.
        """)
    }

    @Test func `does not quietly hand an unnamed row the openai-compatible shape`() throws {
        // The specific claim, not just "something was refused". A build that
        // refused for some other reason would satisfy the test above and still
        // leave the substitution reachable by another route.
        let file = try? read("""
        [provider.x]
        base_url = "https://api.anthropic.com"
        """)

        #expect(file?.providers["x"]?.dialect != .openAICompatible, """
        the row loaded holding `openai_compatible`, which nobody wrote. The \
        dialect selects the request path, the auth shape, the discovery shape and \
        the response parser TOGETHER, so this is not a missing label — it is four \
        wrong decisions made on the user's behalf.
        """)
    }

    @Test func `refuses the whole file rather than leaving the row out of it`() {
        // The `[cli.*]` idiom of dropping an unrunnable row into
        // `unrunnableBackends` is the wrong one here, for the reason the
        // non-HTTP `base_url` rule gives: a dropped provider is a row still
        // sitting in a file the user believes cowork read and accepted.
        #expect(refusal(loading: """
        [cli.fine]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [provider.good]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"

        [provider.silent]
        base_url = "https://api.anthropic.com"
        """) != nil, """
        a file holding one dialect-less provider loaded. The good rows serving \
        anyway is the worst outcome available: the user sees cowork working and \
        never learns one row will be spoken to in a protocol nobody chose.
        """)
    }

    @Test func `names the row and the key, and no innocent row`() throws {
        let refused = try #require(refusal(loading: """
        [provider.good]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"

        [provider.silent]
        base_url = "https://api.anthropic.com"
        """), "nothing was refused at all")
        let message = String(describing: refused)

        #expect(message.contains("provider.silent"), """
        the refusal does not name the row: \(message). A user with several \
        providers cannot act on it.
        """)
        #expect(message.contains("kind"), """
        the refusal does not name the key: \(message). "Something is wrong with \
        this provider" leaves the user to guess which of five keys it is.
        """)
        #expect(!message.contains("provider.good"),
                "the refusal names an innocent row: \(message)")
    }

    @Test func `an absent kind is refused differently from an unrecognised one`() throws {
        // Two different mistakes: one is a key that was never written, the other
        // is a key written wrong. They need different fixes — "add `kind`" and
        // "that is not a dialect cowork speaks" — so one word for both sends
        // half of the users to the wrong answer.
        let absent = try #require(refusal(loading: """
        [provider.x]
        base_url = "https://host"
        """), "an absent kind was not refused")
        let unrecognised = try #require(refusal(loading: """
        [provider.x]
        base_url = "https://host"
        kind = "gpt"
        """), "an unknown dialect is refused today — this arm should never be the failing one")

        #expect(absent != unrecognised, """
        both faults report as \(absent). A key nobody wrote and a key written \
        wrong are different mistakes in different shapes.
        """)
    }

    // MARK: 2 · The false positives — equal weight

    @Test(arguments: ["openai_compatible", "anthropic"])
    func `still loads every reviewed dialect, exactly as written`(named: String) throws {
        let file = try read("""
        [provider.x]
        base_url = "https://host"
        kind = "\(named)"
        """)

        #expect(file.providers["x"]?.dialect == Provider.Dialect(configValue: named), """
        `kind = "\(named)"` is a reviewed dialect and did not survive the load. \
        Closing clause 8 must cost nobody a working row.
        """)
    }

    @Test func `keeps every other provider key working beside the required one`() throws {
        // The whole row, so a change that reached the required key by breaking
        // the reader around it is visible here rather than three suites away.
        let file = try read("""
        [provider.x]
        base_url = "https://host"
        kind = "openai_compatible"
        chat_path = "custom/chat"
        models_path = "custom/models"
        credential = "env:SOME_KEY"
        """)
        let provider = try #require(file.providers["x"])

        #expect(provider.baseURL == "https://host")
        #expect(provider.dialect == .openAICompatible)
        #expect(provider.chatPath == "custom/chat")
        #expect(provider.modelsPath == "custom/models")
        #expect(provider.credential?.name == "SOME_KEY")
    }

    @Test func `a dialect that declares no path still gets its own default, not another's`()
        throws {
        // The reason the four decisions travel together, made observable: the
        // Anthropic shape deliberately has NO default chat path, and the
        // OpenAI-compatible one does. A row that was silently defaulted would
        // have been handed `v1/chat/completions` — somebody else's resource.
        let anthropic = try read("""
        [provider.a]
        base_url = "https://api.anthropic.com"
        kind = "anthropic"
        """)
        let openAI = try read("""
        [provider.o]
        base_url = "https://host"
        kind = "openai_compatible"
        """)

        #expect(anthropic.providers["a"]?.chatPath == nil, """
        the Anthropic shape was given a chat path it does not have. Its path is \
        not the file's default, so a row that omits it must say so rather than \
        address the wrong resource
        """)
        #expect(openAI.providers["o"]?.chatPath == "v1/chat/completions")
    }
}
