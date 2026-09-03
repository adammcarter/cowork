//: @use-case:dispatch.providers.configuration_points_at_a_secret_and_never_holds_one
import Foundation
import Testing

/// The name a well-formed provider row points at. No machine sets it unless a
/// test says so, and it is spelled unlike any other slice's so a hit anywhere
/// belongs to this one.
private let pointedAtName = "COWORK_PVD_CONFIG_TOKEN"

/// What the machine holds under that name. Conspicuous, inert, and not a
/// credential for anything.
private let heldValue = "sk-pvd-CONFIG-RESOLVED-VALUE-006a"

private let providerTask = "PROVIDERS-006: name the smallest prime, and nothing else"
private let providerAnswer = "PROVIDERS-CONFIG-ANSWER-006"

/// Everything a `credential =` may hold that is NOT a pointer to a secret.
///
/// Two families, and the row's claim needs both. The first four are values a
/// person actually pastes — a key, a bare word, a whole header — and each one
/// of them, admitted, is a secret sitting in a file that gets committed. The
/// rest are shapes that PARSE as something: a form cowork has not reviewed, and
/// a name the credential file's own grammar could never define. Those cannot
/// disclose anything, and admitting one is a different injury — an unreachable
/// reference by construction, whose first failure reports a credential as
/// "absent" from a file it could not have been written into.
///
/// **The pairs matter more than the count.** `env:NAME` and `ENV:NAME` differ
/// by case alone; `env:GOOD_NAME` (the control below) and `env:BAD-NAME` differ
/// by one character. A reader that admitted either would look, in every
/// happy-path test there is, exactly like one that does not.
private let notAReference: [(what: String, value: String)] = [
    ("a provider key pasted straight in", "sk-ant-api03-PVD-LITERAL-SECRET-006"),
    ("a bare word somebody typed", "hunter2"),
    ("a whole authorization header", "Bearer PVD-LITERAL-SECRET-006"),
    ("a path to a file holding the secret", "file:/etc/secret"),
    ("a keychain entry", "keychain:cowork"),
    ("a vault path", "vault:prod/key"),
    ("the reviewed form in the wrong case", "ENV:COWORK_PVD_CONFIG_TOKEN"),
    ("a form with no name after it", "env:"),
    ("a name that opens with a digit", "env:1BAD"),
    ("a name with a space in it", "env:BAD NAME"),
    ("a name with a hyphen in it", "env:BAD-NAME"),
]

/// The journey for
/// `dispatch.providers.configuration_points_at_a_secret_and_never_holds_one`.
///
/// ADR 006 clause 1. A configuration file is copied, diffed, pasted into issues
/// and committed, so a secret that has been in one is already spent — and the
/// only thing that makes the file safe to commit is that cowork REFUSES a
/// literal secret rather than using it.
///
/// **The refusal is the behaviour, and only a real process can show it.** The
/// parser saying `nil` is a verdict nobody has to act on: a reader that asked
/// and then fell back to treating the value as a variable NAME would satisfy
/// every assertion about the parser, load the file, serve every tool, and leave
/// the secret sitting in the file it was supposed to be kept out of — while the
/// eventual failure blamed an unset variable. So this suite asks the built
/// executable one question: was anything served at all?
///
/// ```
///   REFUSED   no handshake is answered. Nothing is served on top of a file
///             cowork will not read, which is the difference between refusing
///             a configuration and quietly starting a narrower server.
///   SERVED    the control below, and it is not decoration: without it this
///             suite passes on a build that refuses every configuration ever
///             written, including the good ones.
/// ```
@Suite
struct AProviderPointsAtASecretAndNeverHoldsOneJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: notAReference)
    func `a credential that is not a reference stops cowork serving`(
        row: (what: String, value: String)
    ) throws {
        // Nothing is contacted on this path, so the station names a port
        // nothing listens on rather than paying for a listener per arm.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort,
                                                      credential: row.value)

        #expect(try handshakeAnswered(in: environment) == false, """
        cowork SERVED a configuration whose provider row carries \(row.what) — \
        `credential = "\(row.value.prefix(40))"`. A value that is not a reference is refused \
        rather than used (ADR 006 clause 1): admitted, it is either a secret cowork has \
        accepted out of a file that gets committed, or a pointer at a name nothing can ever \
        define — and both of them fail later, wearing the words of an unset variable.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a reference is read as a form and a name, and the value comes off the machine`()
        throws
    {
        // THE CONTROL, and the row's first outcome measured rather than
        // asserted about a struct. `env:NAME` is understood as a form and a
        // name — observably, because cowork looks the name up on the machine at
        // the moment it needs it and presents what it found. A reader that
        // stored the whole string, or the wrong half of it, reaches this
        // endpoint with the wrong bearer token or with none.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "pointed-at",
                                        replying: completionResponse(saying: providerAnswer))
        try endpoint.start()
        defer { endpoint.stop() }
        #expect(endpoint.isUp, """
        the stub never bound its port, so nothing below is about what cowork presented: \
        \(endpoint.trouble)
        """)
        var environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(pointedAtName)")
        environment[pointedAtName] = heldValue

        let ending = try endpointEnding(task: providerTask, backend: "omlx/qwen",
                                        in: environment)

        #expect(!ending.dispatchWasRefused, """
        a provider row naming `env:\(pointedAtName)`, with that name set on the machine, was \
        refused: \(ending.status.prefix(400))
        """)
        let presented = endpoint.request["Authorization"] ?? "no Authorization header at all"
        #expect(endpoint.request["Authorization"] == "Bearer \(heldValue)", """
        cowork presented `\(presented)`. The row names a FORM and a NAME; the value is looked \
        up under that name at the moment it is needed. Presenting anything else means the \
        reference was stored as something other than the two parts it is: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the file names a variable and never a value, and cowork still cannot dispatch without it`()
        throws
    {
        // The other half of "points at a secret and never holds one": the same
        // row, with nothing set on the machine. The file is byte for byte what
        // it was a moment ago — it holds a NAME — so it cannot supply the
        // credential by itself, and the refusal quotes the pointer rather than
        // anything resolved.
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(stage, named: "unset",
                                        replying: completionResponse(saying: providerAnswer))
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try stage.credentialStation(port: endpoint.port,
                                                      credential: "env:\(pointedAtName)")

        let reply = try dispatchedOnce(task: providerTask, in: environment)

        #expect(reply.isError, """
        a station whose only statement about the credential is a variable NAME dispatched \
        anyway. Nothing on this machine defines that name, so whatever cowork presented did \
        not come from the file: \(reply.text.prefix(400))
        """)
        #expect(reply.text.contains("env:\(pointedAtName)"), """
        the refusal does not name the pointer the file carries, which is the one thing a \
        reader can act on: \(reply.text.prefix(400))
        """)
        #expect(endpoint.received.isEmpty, """
        the task went out to the endpoint without a credential: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }
}

/// One dispatch and its reply, without the wait a refused dispatch has nothing
/// to wait for.
///
/// Its own spelling rather than `credentialDispatch`, which follows every
/// dispatch with a `wait` — against a refusal that is a second call naming an
/// identifier that was never minted, and its error is noise on top of the one
/// answer these rows are about.
func dispatchedOnce(task: String, backend: String = "omlx/qwen",
                    in environment: [String: String]) throws -> [String: Any] {
    try converse([
        { _ in .initialize },
        { _ in .initialized },
        { _ in .call(id: 2, "dispatch_start",
                     ["intent": "a journey dispatch", "task": task, "backend": backend, "workspace": NSNull()]) },
    ], environment: environment)[2] ?? [:]
}
//: @use-case:end dispatch.providers.configuration_points_at_a_secret_and_never_holds_one
