@testable import CoworkKit
import Foundation
import Testing

/// A `[provider.*]` `base_url` that is not an HTTP(S) endpoint is a
/// configuration error, not a URL Session will "just fetch".
///
/// Measured against the shipped binary: a row with
/// `base_url = "file:///Users/adamcarter/cowork-ssrf-probe"` and
/// `chat_path = "fake-secret.txt"` loaded, dispatched, and wrote the file's
/// contents into the transcript. `URLSession` ignores the HTTP method on a
/// `file://` URL and hands back bytes; `EndpointRelay` is HTTP-only by
/// construction (POST/GET, status read only from `HTTPURLResponse`, cookies
/// disabled). So the allow-list is exactly `http` and `https`.
///
/// ```
///   THE FUNNEL   Configuration.provider(named:from:) — every provider row
///                passes through it, so the rule has one home, beside the
///                existing secret-in-URL refusal
///   THE MOMENT   LOAD, not dispatch. A configuration error is a reason to
///                refuse service, not something to discover on the first
///                request — and a file: URL that has already been fetched
///                is a secret already spent
///   THE SHAPE    a refusal that names the table and the key; the
///                offending bytes never need to be repeated
/// ```
///
/// **The false-positive arms below carry equal weight.** `http://127.0.0.1:8062`
/// is a real row in the user's shipped config (`[provider.omlx-local]`). A
/// rule that refused it, or the other three shipped HTTPS rows, or an
/// uppercased `HTTPS://` (the same scheme), would be worse than the defect:
/// the defect exposes a file somebody pointed at, and an over-eager rule
/// takes working configuration away from everybody.
///
/// `chat_path` and `models_path` are paths, not URLs. This rule must not
/// catch them.
///
/// BUILDER: add `Configuration.Invalid.urlIsNotAnHTTPEndpoint(table:key:)`
/// and throw it from `provider(named:from:)` after the string is read,
/// beside `refuseIfURLCarriesASecret`. These tests do not mention the case
/// so they compile today and fail because the file loads.
@Suite
struct AProviderURLIsAnHTTPEndpointOrItIsRefusedTests {

    /// The obvious fake, in the idiom `ASecretSmuggledIntoAConfiguredURLIsRefusedTests`
    /// already uses. A fixture that looks like a real key is one somebody
    /// eventually pastes somewhere real.
    static let sentinel = "sk-journey-literal-secret-value"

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

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(source: text)
    }

    /// One provider row and nothing else, so a refusal can only have come from
    /// the URL under test.
    private func oneProvider(baseURL: String) -> String {
        """
        [provider.x]
        base_url = "\(baseURL)"
        kind = "openai_compatible"
        """
    }

    // MARK: 1 · A scheme EndpointRelay cannot speak, or no scheme at all

    /// Every one of these is a string `URLSession` will accept and treat as
    /// something other than an HTTP endpoint. The first is the measured
    /// exploit; the rest are the same hole under a different spelling.
    static let urlsThatAreNotHTTP = [
        // The measured exploit: file:// through URLSession ignores the method
        // and hands back bytes; those bytes became the dispatch transcript.
        "file:///Users/adamcarter/cowork-ssrf-probe/fake-secret.txt",
        // RFC 3986 schemes are case-insensitive. A reader that compared
        // lowercased text would catch this; one that compared the raw prefix
        // would not, and URLSession would still open the file.
        "FILE:///etc/passwd",
        "ftp://host/x",
        "gopher://host/",
        "data:text/plain,hello",
        "jar:file:///x",
        // EndpointRelay cannot speak either WebSocket scheme.
        "ws://host/",
        "wss://host/",
        // No scheme at all. A path is not an HTTP endpoint, and neither is a
        // host:port with the scheme left off — the latter is how a user writes
        // the omlx-local row when they forget `http://`.
        "/just/a/path",
        "127.0.0.1:8062",
    ]

    @Test(arguments: urlsThatAreNotHTTP)
    func `refuses a base_url that is not an HTTP endpoint`(url: String) {
        #expect(refusal(loading: oneProvider(baseURL: url)) != nil, """
        `\(url)` loaded. EndpointRelay is HTTP-only; a scheme it cannot speak \
        (or no scheme at all) is a configuration error, and the row that just \
        loaded will be fetched as whatever URLSession makes of it.
        """)
    }

    // MARK: 2 · The false positives — equal weight, and the expensive direction

    /// Live shapes, several of them from the user's own configuration. A fix
    /// that refuses any of these is worse than the bug it closes.
    static let httpEndpoints = [
        // Real row in the user's shipped config (`[provider.omlx-local]`).
        "http://127.0.0.1:8062",
        "https://integrate.api.nvidia.com",
        "https://dashscope-intl.aliyuncs.com/compatible-mode",
        "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode",
        // Uppercase scheme is the SAME scheme and must load.
        "HTTPS://HOST/v1",
        "HTTP://127.0.0.1:8062",
        "http://localhost:1234/v1",
    ]

    @Test(arguments: httpEndpoints)
    func `still loads an HTTP base_url, and stores it exactly as written`(url: String) throws {
        let file = try read(oneProvider(baseURL: url))

        // Both halves. That it loaded, AND that the value stored is the value
        // written — a fix that lowercases, strips or rewrites the URL on the
        // way past is its own defect wearing this fix's clothes.
        #expect(file.providers["x"]?.baseURL == url, """
        `\(url)` did not survive the load unchanged. It is an HTTP(S) endpoint, \
        and the refusal must cost nobody a working row.
        """)
    }

    @Test(arguments: [("chat_path", "v1/chat/completions"),
                      ("models_path", "v1/models"),
                      // A path that LOOKS like a non-HTTP URL. This rule is
                      // on `base_url` alone; catching a path here would
                      // refuse a row whose endpoint is fine.
                      ("chat_path", "file:///not-a-url-this-is-a-path")])
    func `still loads an ordinary configured path`(key: String, value: String) throws {
        let file = try read("""
        [provider.x]
        base_url = "https://host"
        kind = "openai_compatible"
        \(key) = "\(value)"
        """)

        let stored = key == "chat_path" ? file.providers["x"]?.chatPath
            : file.providers["x"]?.modelsPath
        #expect(stored == value, """
        `\(key) = "\(value)"` did not survive the load unchanged. It is a path, \
        not a URL, and this rule must not catch it.
        """)
    }

    // MARK: 3 · The refusal is its own word, names the row, and takes the file

    @Test func `a non-HTTP base_url is refused differently from a smuggled secret`() throws {
        // Same table, two doors, and the fix must not put both behind one word.
        // A `file://` fault reported as `urlCarriesASecret` sends the user to
        // look for a credential that is not there.
        let fromScheme = try #require(refusal(loading: oneProvider(
            baseURL: "file:///Users/adamcarter/cowork-ssrf-probe/fake-secret.txt"
        )), "the non-HTTP URL was not refused")

        let fromSecret = try #require(refusal(loading: oneProvider(
            baseURL: "https://user:\(Self.sentinel)@host/v1"
        )), "a smuggled secret is refused today — this arm should never be the failing one")

        #expect(fromScheme != fromSecret, """
        both faults report as \(fromScheme). They are different mistakes in \
        different shapes and need different fixes, so one word for both sends \
        a user to read the key looking for a secret that is not there.
        """)
    }

    @Test func `the refusal names the table and the key it was written under`() throws {
        let refused = try #require(refusal(loading: """
        [provider.good]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"

        [provider.poisoned]
        base_url = "file:///Users/adamcarter/cowork-ssrf-probe/fake-secret.txt"
        kind = "openai_compatible"
        """), "nothing was refused at all")

        let message = String(describing: refused)

        #expect(message.contains("provider.poisoned"), """
        the refusal does not name the row: \(message). A user with several \
        providers cannot act on it.
        """)
        #expect(message.contains("base_url"), """
        the refusal does not name the key: \(message). Naming the table alone \
        points at a row with three string keys in it and leaves the user to \
        guess which one is the problem.
        """)
        #expect(!message.contains("provider.good"), """
        the refusal names an innocent row: \(message)
        """)
    }

    @Test func `a non-HTTP provider refuses the whole file rather than being left out of it`() {
        // An unrunnable `[cli.*]` row IS dropped and reported in
        // `unrunnableBackends`. That is the wrong idiom here. A dropped
        // provider is a `file://` row still sitting in a file the user
        // believes cowork read and accepted.
        #expect(refusal(loading: """
        [cli.fine]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [provider.good]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"

        [provider.poisoned]
        base_url = "file:///Users/adamcarter/cowork-ssrf-probe/fake-secret.txt"
        kind = "openai_compatible"
        """) != nil, """
        a file holding one non-HTTP provider loaded. The good rows serving \
        anyway is the worst outcome available: the user sees cowork working \
        and never learns a row will be fetched as a local file.
        """)
    }
}
