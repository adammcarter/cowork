//: @use-case:credential.source.the_grammar_is_an_ordered_pipeline
import Foundation
import Testing

/// One file, and the one value the twelve steps of clause 17 produce from it.
///
/// At file scope rather than nested, so the table can be written once and read
/// as a table — the shapes are the specification here, and burying them inside
/// the suite would put the interesting part behind the machinery.
struct GrammarShape: Sendable, CustomStringConvertible {
    let named: String
    let file: String
    let value: String
    var description: String { named }
}

private let token = CredentialPayload.reference
private let secret = CredentialPayload.fromFile

private let grammarShapes: [GrammarShape] = [
    GrammarShape(named: "a plain assignment",
                 file: "\(token)=\(secret)\n", value: secret),
    GrammarShape(named: "an export prefix",
                 file: "export \(token)=\(secret)\n", value: secret),
    GrammarShape(named: "an export prefix separated by a tab",
                 file: "export\t\(token)=\(secret)\n", value: secret),
    // Step 9: layout is trimmed around the name and around the STILL-QUOTED
    // value. ASCII space and tab and nothing else — a Unicode-aware trim would
    // eat credential bytes.
    GrammarShape(named: "layout around the name and the value",
                 file: "  \t\(token) \t = \t\(secret)  \t\n", value: secret),
    GrammarShape(named: "a matching quote pair",
                 file: "\(token)=\"\(secret)\"\n", value: secret),
    // Step 11, and the order is the whole of it: strip the pair, do NOT trim the
    // interior again. `trim-then-unquote` and `unquote-then-trim` disagree here
    // and only one of them keeps the user's secret intact.
    GrammarShape(named: "a quote pair whose interior keeps its spaces",
                 file: "\(token) = \" \(secret) \" \n", value: " \(secret) "),
    // The supported quotes are ASCII double and single, THOSE TWO AND NO
    // OTHERS, so every rule the double-quoted form obeys the single-quoted one
    // obeys too.
    GrammarShape(named: "a matching single-quote pair",
                 file: "\(token)='\(secret)'\n", value: secret),
    GrammarShape(named: "a single-quote pair whose interior keeps its spaces",
                 file: "\(token) = ' \(secret) ' \n", value: " \(secret) "),
    // Round three's finding 12. `TOKEN="` has a first byte and a last byte that
    // are the same quote, and no pair between them.
    GrammarShape(named: "a lone double quote, which is a one-character secret",
                 file: "\(token)=\"\n", value: "\""),
    GrammarShape(named: "a lone single quote, which is a one-character secret",
                 file: "\(token)='\n", value: "'"),
    // ONE MATCHING pair. These two are both supported and they do not match
    // each other, so there is no pair here and every byte is value.
    GrammarShape(named: "a double quote opened and a single quote closed",
                 file: "\(token)=\"\(secret)'\n", value: "\"\(secret)'"),
    // "And no others": a backtick pair is not a quote pair, and its bytes are
    // part of the secret.
    GrammarShape(named: "a backtick pair, which is not a supported quote",
                 file: "\(token)=`\(secret)`\n", value: "`\(secret)`"),
    GrammarShape(named: "a value containing an equals sign",
                 file: "\(token)=a=\(secret)\n", value: "a=\(secret)"),
    GrammarShape(named: "a hash immediately after the equals",
                 file: "\(token)=#\(secret)\n", value: "#\(secret)"),
    GrammarShape(named: "something that looks like a trailing comment",
                 file: "\(token)=\(secret) # rotate-me\n", value: "\(secret) # rotate-me"),
    GrammarShape(named: "something that looks like an interpolation",
                 file: "\(token)=${OTHER}\n", value: "${OTHER}"),
    GrammarShape(named: "a CRLF line ending",
                 file: "\(token)=\(secret)\r\n", value: secret),
    // Step 4: a BOM is stripped at byte offset ZERO only.
    GrammarShape(named: "a byte-order mark at offset zero",
                 file: "\u{FEFF}\(token)=\(secret)\n", value: secret),
    GrammarShape(named: "comments and blank lines around it",
                 file: "# a comment\n\n \t \n\(token)=\(secret)\n# another\n", value: secret),
    GrammarShape(named: "a comment indented with layout",
                 file: "   \t# the first non-layout byte is a hash\n\(token)=\(secret)\n",
                 value: secret),
    GrammarShape(named: "no trailing newline at all",
                 file: "\(token)=\(secret)", value: secret),
]

/// Four files that parse perfectly and define nothing usable.
private let emptyValueShapes: [String] = [
    // Step 12: an empty result after all of it is ABSENCE, matching what
    // `EnvironmentCredentials` already does with an empty variable.
    "\(token)=\n",
    // `TOKEN=""` is the empty string and therefore absent — the other half of
    // the two-byte rule that makes `TOKEN="` a one-character secret.
    "\(token)=\"\"\n",
    "\(token)=''\n",
    // Layout only, trimmed away at step 9.
    "\(token)=   \t \n",
]

/// The journey for `credential.source.the_grammar_is_an_ordered_pipeline`.
///
/// Clause 17 specifies the parser as twelve ordered steps because the transforms
/// do not commute: trim-then-unquote and unquote-then-trim disagree about
/// `TOKEN = " abc " `. Clause 18 removes two rules the parser had no fact by
/// which to enforce — every byte after the first `=` is value, `#`, `$`, `{` and
/// `}` included, and nothing is expanded or stripped.
///
/// ```
///   THE SHAPES WITH TEETH
///     TOKEN="            the ONE-CHARACTER SECRET `"`. First and last byte
///                        are the same quote and there is no pair, which is
///                        why the rule is "at least TWO bytes". `TOKEN='` is
///                        the same, because the supported quotes are ASCII
///                        double and single, those two and no others
///     TOKEN = " abc "    the pair is stripped and the interior is NOT
///                        trimmed again — a secret whose spaces are its own
///     TOKEN=a=b          the FIRST `=` splits, so a value may contain one
///     TOKEN=#abc         value, not a comment
///     TOKEN=${OTHER}     value, not an interpolation. Nothing is expanded
///     TOKEN=abc<CR><LF>  one terminal CR stripped, so a CRLF file works
/// ```
///
/// Every arm reads the value off the WIRE rather than out of a rendering,
/// because a resolved credential is never rendered anywhere — the request is the
/// only place it is observable at all.
@Suite
struct TheGrammarIsAnOrderedPipelineJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "grammar",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test(arguments: grammarShapes)
    func `the twelve steps produce one value`(shape: GrammarShape) throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredentialFile(shape.file)

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        `.env` holding \(shape.named) was not read as an assignment at all: \
        \(answer.reply.text.prefix(400))
        """)
        // Matched against the RAW bytes the endpoint recorded, with the header's
        // own terminator, so a value whose own spaces are part of the secret is
        // compared exactly rather than through a parser that trims them off
        // again on the way in.
        #expect(endpoint.received.contains("Bearer \(shape.value)\r\n"), """
        `.env` holding \(shape.named) must resolve to exactly `\(shape.value)`. What travelled \
        was `\(endpoint.request["Authorization"] ?? "no Authorization header at all")`: \
        \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: emptyValueShapes)
    func `an empty value is absence rather than a credential`(file: String) throws {
        // Otherwise cowork sends an empty bearer token and blames the provider
        // for rejecting it.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredentialFile(file)

        let answer = try credentialDispatch(in: environment)

        #expect(answer.reply.isError, """
        an empty value was resolved as a credential and a dispatch was admitted on it: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.absent], """
        an empty value answered \(outcomesNamed(in: answer.reply.text)). It is ABSENCE — the \
        file parsed perfectly and defines nothing usable, which is not a fault of the source: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.received.isEmpty, """
        an empty bearer token was sent: \(endpoint.received.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_grammar_is_an_ordered_pipeline
