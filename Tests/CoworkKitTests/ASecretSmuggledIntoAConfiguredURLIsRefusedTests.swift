//: @use-case:dispatch.providers.a_url_that_carries_a_secret_is_refused_at_load
@testable import CoworkKit
import Foundation
import Testing

/// ADR 008 clause 6, verbatim: "**URLs contain no secrets.** User-info
/// components and credential query parameters are refused."
///
/// This is not a missing feature. It is a BYPASS of a rule cowork already
/// enforces, one key away in the same function. `Configuration.provider(named:
/// from:)` refuses a literal secret written into `credential` — that is
/// `credentialNotAReference`, and there is a journey arm proving it — and then
/// accepts `base_url` on presence and string-ness alone. So
///
/// ```
///   credential = "sk-…"                      REFUSED, since ADR 006 clause 1
///   base_url   = "https://u:sk-…@host/v1"    loaded, stored, and sent
/// ```
///
/// are the same secret in the same table, and only one of them stops the load.
/// The WHY is `Credential.swift`'s and needs no restatement to apply here: a
/// config file is copied, diffed, pasted into issues and committed, and a
/// secret that has been in one is already spent. Nothing about that reasoning
/// asks which key the secret was written under.
///
/// **The product already knows about this attack and defends only the display.**
/// `Capabilities.redacted(_:)` rebuilds `scheme://host[:port]` precisely because
/// "a caller could put `https://user:token@host/v1?key=…` there". That is a
/// formatter, not a predicate: it protects the transcript and says nothing about
/// what is STORED and SENT. Redaction guards the diagnostic; this guards the
/// configuration.
///
/// ```
///   THE FUNNEL   Configuration.provider(named:from:) — every provider row
///                passes through it, so the rule has one home
///   THE MOMENT   LOAD, not dispatch. ADR 005 clause 2: a configuration error
///                is a reason to refuse service, not something to discover on
///                the first request
///   THE SHAPE    the same refusal shape as a literal `credential` — the table
///                named, and the offending bytes never repeated
/// ```
///
/// **The false-positive arms below carry equal weight.** A rule that refused
/// `https://host/v1?version=2024-05-01`, or `https://host/v1/models/
/// user@example.com`, would be worse than the defect: the defect exposes a
/// secret somebody chose to write, and an over-eager rule takes working
/// configuration away from everybody. `api-version`, `max_tokens`, `tokenizer`,
/// `keyword`, `author`, `SignatureVersion` and an `@` outside the authority are
/// all in here on purpose — they are what a substring or prefix match gets
/// wrong.
@Suite
struct ASecretSmuggledIntoAConfiguredURLIsRefusedTests {

    /// The obvious fake, in the idiom `ABrokenFileIsRefusedJourney` already
    /// uses for exactly this purpose. A fixture that looks like a real key is
    /// one somebody eventually pastes somewhere real.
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

    // MARK: 1 · Userinfo — the authority is not a place to keep a password

    /// Every one of these is a URL a person actually writes: `curl` accepts the
    /// shape, so a user who got a gateway working with `curl -u` copies the
    /// whole string into `base_url` and never learns their key is now in a file
    /// they commit.
    static let urlsCarryingUserinfo = [
        // The canonical smuggle: user and password, password is the secret.
        "https://user:\(sentinel)@host/v1",
        // Bare `user@`, where the SECRET IS THE USERNAME. Several gateways take
        // a token as the basic-auth user with an empty password, so a rule that
        // only looked at the password half would miss the commonest real case.
        "https://\(sentinel)@host/v1",
        // A username that is not secret, with the password half empty. Still a
        // userinfo component, and still a `base_url` about to have a key pasted
        // into it.
        "https://user:@host/v1",
        // An empty userinfo component. Carries no secret today; refused because
        // the rule is on the URL's SHAPE, and a shape cowork tolerates is a
        // shape somebody fills in later.
        "https://@host/v1",
        // Uppercase, because a rule written against lowercased text would let
        // this through while `URLSession` sent the credential regardless.
        "HTTPS://USER:\(sentinel)@HOST/v1",
        // Userinfo hiding behind a port and an ordinary query — the shape most
        // likely to read as "fine" at a glance.
        "https://user:\(sentinel)@host:8443/v1?stream=true",
        // Percent-encoded, which is how a key containing `@` or `:` has to be
        // written. `%2D` is `-`, so this decodes to exactly the sentinel above.
        // `URLComponents` decodes `.user` and `.password`, so a reader that asks
        // the parser gets this for free and one that scans the raw string does
        // not — and the refusal must not put the DECODED bytes in its message
        // either, which the last test in the file holds it to.
        "https://user:sk%2Djourney%2Dliteral%2Dsecret%2Dvalue@host/v1",
    ]

    @Test(arguments: urlsCarryingUserinfo)
    func `refuses a base_url whose authority carries userinfo`(url: String) {
        #expect(refusal(loading: oneProvider(baseURL: url)) != nil, """
        `\(url)` loaded. ADR 008 clause 6 refuses user-info components, and the row that just \
        loaded will put those bytes on every request it makes — from a file the user can commit.
        """)
    }

    @Test func `refuses userinfo whether or not the row also names a credential`() {
        // The two keys are independent. A row with a perfectly good
        // `env:` pointer is exactly the row whose author believes their
        // configuration is safe to commit, so the smuggled copy in the URL is
        // the one nobody is looking for.
        let withPointer = """
        [provider.x]
        base_url = "https://user:\(Self.sentinel)@host/v1"
        kind = "openai_compatible"
        credential = "env:SOME_API_KEY"
        """

        #expect(refusal(loading: withPointer) != nil, """
        a row naming `env:SOME_API_KEY` still smuggled a literal secret through `base_url`. \
        A valid credential reference elsewhere in the row does not make the URL clean.
        """)
    }

    /// `URLComponents(string:)` returns nil for this one — a space in the host.
    /// A reader that parses and gives up on nil FAILS OPEN, and the smuggled
    /// bytes stay in the committed file.
    ///
    /// The narrow claim, so this cannot become "cowork refuses URLs it cannot
    /// parse": what is refused is an unparseable URL whose AUTHORITY — the text
    /// between `://` and the first `/`, `?` or `#` — contains `@`. A URL cowork
    /// cannot parse and that carries no `@` in its authority loads exactly as it
    /// does today, which the false-positive arms hold it to.
    @Test func `refuses userinfo in a base_url the URL parser cannot take apart`() {
        #expect(refusal(loading: oneProvider(baseURL: "https://user:\(Self.sentinel)@ho st/v1")) != nil, """
        an unparseable URL carrying userinfo loaded. `URLComponents` answers nil for it, so a \
        reader that gives up on nil fails OPEN — and the reason to refuse is that the secret is \
        in a committed file, which holds whether or not the request would ever have been made.
        """)
    }

    // MARK: 2 · A credential-shaped query parameter

    /// The vocabulary, as the spellings a person writes. The rule underneath is
    /// WHOLE-NAME equality after lowercasing and dropping `-`, `_` and `.`, so
    /// `api_key`, `API-KEY` and `apiKey` are one name and `api-version` is not
    /// that name at all.
    ///
    /// Never a substring or prefix match. `max_tokens`, `tokenizer`, `keyword`,
    /// `author` and `signal` are live query parameters that contain `token`,
    /// `key`, `auth` and `sig`, and the false-positive arms hold them.
    static let credentialShapedParameters = [
        // Google's `?key=AIza…` — the canonical API key in a query string.
        "key", "API_KEY", "api_key", "api-key", "apikey", "apiKey",
        // Anthropic's header name, which gateways mirror into a query.
        "x-api-key", "X-API-Key",
        // AWS and Azure API Management, where the name IS the secret's name.
        "access_key", "secret_key", "subscription-key",
        // Bearer material. RFC 6750 §2.3 puts `access_token` in a query and
        // deprecates it; a refresh or id token is worse, because one mints more
        // and the other is an assertion of identity.
        "token", "access_token", "refresh_token", "id_token", "auth_token",
        "sas_token", "security_token", "X-Amz-Security-Token",
        // The header name and its short form, both written into queries.
        "auth", "authorization",
        "secret", "client_secret",
        "password", "passwd", "pwd",
        "credential", "credentials", "X-Amz-Credential",
        // A presigned URL's signature IS the credential: possessing the string
        // is possessing the authority, for as long as it has left.
        "sig", "signature", "X-Amz-Signature",
    ]

    @Test(arguments: credentialShapedParameters)
    func `refuses a base_url carrying a credential-shaped query parameter`(name: String) {
        let url = "https://host/v1?\(name)=\(Self.sentinel)"

        #expect(refusal(loading: oneProvider(baseURL: url)) != nil, """
        `?\(name)=` loaded with a secret in it. ADR 008 clause 6 refuses credential query \
        parameters, and this one rides on every request the row makes — after being committed.
        """)
    }

    @Test(arguments: ["ignore=1&token=\(sentinel)",
                      "api_key=\(sentinel)&region=us-east-1",
                      "a=1&b=2&sig=\(sentinel)&c=3"])
    func `finds a credential-shaped parameter wherever it sits in the query`(query: String) {
        // A reader that only looked at the first parameter would be satisfied by
        // one harmless name in front of the secret — and writing one is free.
        #expect(refusal(loading: oneProvider(baseURL: "https://host/v1?\(query)")) != nil, """
        `?\(query)` loaded. The parameter's position in the query is not something the rule may \
        depend on, because moving it costs an attacker one character.
        """)
    }

    @Test(arguments: ["https://host/v1?%61pi_key=\(sentinel)",
                      "https://host/v1?api%5Fkey=\(sentinel)"])
    func `refuses a credential-shaped parameter written in percent-encoding`(url: String) {
        // `%61` is `a` and `%5F` is `_`. `URLComponents.queryItems` DECODES the
        // name and `percentEncodedQueryItems` does not, so this arm is the
        // difference between the two — and the encoded spelling is what a
        // scanner over raw text misses while every HTTP server on earth decodes
        // it back.
        #expect(refusal(loading: oneProvider(baseURL: url)) != nil, """
        `\(url)` loaded. The parameter name decodes to a credential-shaped one, which is what \
        the server receiving it will see.
        """)
    }

    @Test(arguments: ["https://host/v1?TOKEN=", "https://host/v1?api_key"])
    func `refuses a credential-shaped parameter carrying no value at all`(url: String) {
        // The rule is on the NAME, never on whether the value looks secret
        // enough. A value-sniffing rule is a heuristic about data, and the
        // repository's whole idiom is structural refusal —
        // `credentialNotAReference` refuses `"hello"` in `credential` just as
        // firmly as it refuses a real key. An empty `?TOKEN=` is a user with
        // their key on the clipboard.
        #expect(refusal(loading: oneProvider(baseURL: url)) != nil, """
        `\(url)` loaded. The rule is the parameter's NAME: a reader that waited for a \
        secret-looking value would be guessing at data, and would have to guess again for \
        every key format any provider ever invents.
        """)
    }

    // MARK: 3 · The false positives — equal weight, and the expensive direction

    /// Live shapes, several of them from the user's own configuration. A fix
    /// that refuses any of these is worse than the bug it closes: the bug leaks
    /// a secret somebody chose to write, and this takes working configuration
    /// away from everybody who wrote none.
    static let ordinaryURLs = [
        "https://host",
        "http://127.0.0.1:8062",
        "https://host/v1",
        "https://host/openai/v1",
        "https://host:8443/v1",
        "https://host/v1/",
        "https://host/",
        // Real rows from the user's own file.
        "https://integrate.api.nvidia.com",
        "https://dashscope-intl.aliyuncs.com",
        "https://api.anthropic.com/v1",
        // `@` OUTSIDE THE AUTHORITY. `URLComponents` puts none of these in
        // `.user`, and a `baseURL.contains("@")` check refuses all three.
        "https://host/v1/models/user@example.com",
        "https://host/v1?contact=a@b.com",
        "https://host/v1#section@two",
        // A query with several ordinary parameters in it.
        "https://host/v1?a=1&b=2",
        // Every ordinary part at once — scheme, host, port, path and query —
        // so the refusal cannot be a rule about complexity.
        "http://127.0.0.1:8062/v1?stream=true&region=us-east-1",
    ]

    @Test(arguments: ordinaryURLs)
    func `still loads an ordinary base_url, and stores it exactly as written`(url: String) throws {
        let file = try read(oneProvider(baseURL: url))

        // Both halves. That it loaded, AND that the value stored is the value
        // written — ADR 008 clause 5 says cowork never upgrades, downgrades or
        // rewrites the URL, so a fix that strips or normalises on the way past
        // is its own defect wearing this fix's clothes.
        #expect(file.providers["x"]?.baseURL == url, """
        `\(url)` did not survive the load unchanged. It is a URL with no secret in it, and the \
        refusal must cost nobody a working row.
        """)
    }

    /// Every one of these contains `key`, `token`, `auth`, `sig`, `pass` or
    /// `secret` as a SUBSTRING and is not a credential. `api-version` is Azure
    /// OpenAI's own live spelling; `SignatureVersion=4` names an algorithm, not
    /// a signature.
    static let ordinaryParameters = [
        "version", "api-version", "api_version", "apiVersion",
        "region", "deployment", "model", "stream", "format", "encoding_format",
        "max_tokens", "tokenizer", "tokens", "keyword", "keywords",
        "author", "authority", "signal", "SignatureVersion", "passthrough",
        "user", "username", "account", "project", "beta",
    ]

    @Test(arguments: ordinaryParameters)
    func `still loads an ordinary query parameter`(name: String) throws {
        let url = "https://host/v1?\(name)=2024-05-01"
        let file = try read(oneProvider(baseURL: url))

        #expect(file.providers["x"]?.baseURL == url, """
        `?\(name)=` was refused or rewritten. It is not a credential, and refusing it breaks a \
        row that works today — `api-version` alone is how every Azure OpenAI endpoint is \
        addressed.
        """)
    }

    @Test func `an identity in the query is not an authority`() throws {
        // Argued rather than assumed, because it is the boundary of the rule and
        // the place it is easiest to over-reach: `?user=adam` names WHO, and a
        // multi-tenant local server takes exactly that. Knowing a username is
        // not being able to act as them. `user@` in the AUTHORITY is a different
        // matter and is refused above — RFC 3986 userinfo is an authentication
        // component by definition, which is why `curl` and every browser treat
        // it as one.
        let url = "https://host/v1?user=adam&account=research"
        #expect(try read(oneProvider(baseURL: url)).providers["x"]?.baseURL == url)
    }

    // MARK: 4 · The refusal names the row, so a person can go and fix it

    @Test func `the refusal names the table and the key it was written under`() throws {
        let refused = try #require(refusal(loading: """
        [provider.good]
        base_url = "https://127.0.0.1:8062"
        kind = "openai_compatible"

        [provider.poisoned]
        base_url = "https://user:\(Self.sentinel)@host/v1"
        kind = "openai_compatible"
        """), "nothing was refused at all")

        // `main.swift` writes `cowork: <path>: \(error)` to standard error and
        // exits 78, so the enum's own description IS the message a user reads.
        let message = String(describing: refused)

        #expect(message.contains("provider.poisoned"), """
        the refusal does not name the row: \(message). A user with several providers cannot act \
        on it — `credentialNotAReference(table:)` names its table for exactly this reason.
        """)
        #expect(message.contains("base_url"), """
        the refusal does not name the key: \(message). Naming the table alone points at a row \
        with three string keys in it and leaves the user to guess which one is the problem.
        """)
        #expect(!message.contains("provider.good"), """
        the refusal names an innocent row: \(message)
        """)
    }

    @Test func `a smuggled URL is refused differently from a literal credential`() throws {
        // Same table, two doors, and the fix must not put both behind one word.
        // A `base_url` fault reported as `credentialNotAReference` sends the
        // user to look at the `credential` key — which, in the row below, is
        // either absent or perfectly correct.
        let fromURL = try #require(refusal(loading: """
        [provider.x]
        base_url = "https://user:\(Self.sentinel)@host/v1"
        kind = "openai_compatible"
        """), "the smuggled URL was not refused")

        let fromCredential = try #require(refusal(loading: """
        [provider.x]
        base_url = "https://api.example.com"
        kind = "openai_compatible"
        credential = "\(Self.sentinel)"
        """), "a literal credential is refused today — this arm should never be the failing one")

        #expect(fromURL != fromCredential, """
        both faults report as \(fromURL). They are different mistakes in different keys and \
        need different fixes, so one word for both sends a user to read the key that is fine.
        """)
    }

    // MARK: 5 · The refusal does not repeat what it refused

    /// Refusing a smuggled secret by echoing it into an error string is the same
    /// leak wearing a different hat — and a louder one, because a refusal is
    /// precisely the text a user pastes into an issue.
    ///
    /// This is not hypothetical here. `EndpointRelay.request` already answers
    /// ``the provider's base URL and its path do not make a URL`` by
    /// interpolating `provider.baseURL` verbatim, so a smuggled secret that
    /// loads has a diagnostic waiting for it downstream. Refusing at load is
    /// what stops it ever getting there.
    @Test(arguments: urlsCarryingUserinfo
        + credentialShapedParameters.map { "https://host/v1?\($0)=\(sentinel)" })
    func `the refusal never repeats the secret it refused`(url: String) throws {
        let refused = try #require(refusal(loading: oneProvider(baseURL: url)), """
        `\(url)` was not refused at all, so there is no refusal to inspect.
        """)

        let message = String(describing: refused)

        #expect(!message.contains(Self.sentinel), """
        the refusal repeats the secret: \(message). ADR 006 clause 4 makes a diagnostic a sink \
        a secret may not enter, and a refusal is the one diagnostic a user is certain to copy.
        """)
        #expect(!message.contains(url), """
        the refusal repeats the whole URL, and the secret is inside it: \(message)
        """)
    }

    // MARK: 6 · One poisoned row refuses the file, rather than being dropped

    @Test func `a poisoned provider refuses the whole file rather than being left out of it`() {
        // The distinction that has to be made deliberately: an unrunnable
        // `[cli.*]` row IS dropped and reported in `unrunnableBackends`, so
        // "drop the bad row and serve the rest" is an idiom this reader already
        // has. It is the wrong one here. A dropped provider is a secret still
        // sitting in a file the user believes cowork read and accepted, and ADR
        // 005 clause 2 makes a configuration error a reason to refuse service.
        #expect(refusal(loading: """
        [cli.fine]
        executable = "/bin/sh"
        args = ["{task}"]
        task_delivery = "argv"

        [provider.good]
        base_url = "http://127.0.0.1:8062"
        kind = "openai_compatible"

        [provider.poisoned]
        base_url = "https://host/v1?api_key=\(Self.sentinel)"
        kind = "openai_compatible"
        """) != nil, """
        a file holding one poisoned provider loaded. The good rows serving anyway is the worst \
        outcome available: the user sees cowork working and never learns their key is in a file \
        they are about to commit.
        """)
    }

    // MARK: 7 · The adjacent door — the same query rides on `chat_path`

    /// FOUND IN A SECOND PASS, and outside the brief that asked for `base_url`.
    /// It is the same rule through a key one line further down, and it is not
    /// theoretical: `EndpointRelay.request` joins base and path AS TEXT —
    /// `URL(string: "\(base)/\(leaf)")`, deliberately, so that "what goes on
    /// the wire is exactly what the two configured strings say". A query
    /// smuggled into `chat_path` therefore reaches the wire by the identical
    /// route, from the identical file.
    ///
    /// Cut this test if the user scopes the work to `base_url` alone — but cut
    /// it as a decision, because a fix that closes one door of two leaves the
    /// same defect reachable.
    ///
    /// Userinfo is not tested here: a path has no authority to put it in.
    @Test(arguments: [("chat_path", "v1/chat/completions?api_key=\(sentinel)"),
                      ("chat_path", "/v1/chat?access_token=\(sentinel)"),
                      ("models_path", "v1/models?key=\(sentinel)")])
    func `refuses a credential-shaped query on a configured path`(key: String, value: String) {
        #expect(refusal(loading: """
        [provider.x]
        base_url = "https://host"
        kind = "openai_compatible"
        \(key) = "\(value)"
        """) != nil, """
        `\(key) = "\(value)"` loaded. It is joined to the base URL as text and sent, so this is \
        `base_url`'s defect one key further down the same table.
        """)
    }

    @Test(arguments: [("chat_path", "v1/chat/completions"),
                      ("chat_path", "/openai/deployments/gpt/chat?api-version=2024-02-01"),
                      ("models_path", "v1/models"),
                      ("models_path", "v1/models?limit=100")])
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
        `\(key) = "\(value)"` did not survive the load unchanged, and there is no secret in it.
        """)
    }
}
//: @use-case:end dispatch.providers.a_url_that_carries_a_secret_is_refused_at_load
