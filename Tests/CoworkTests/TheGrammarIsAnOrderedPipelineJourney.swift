//: @use-case:credential.source.the_grammar_is_an_ordered_pipeline
import Foundation
import Testing

/// One assignment, and the one value the twelve steps of clause 17 produce
/// from it.
///
/// Each shape gets a NAME OF ITS OWN, and that is the load-bearing part of this
/// file rather than bookkeeping. Every shape used to sit alone in a file of one
/// line, which meant a parser that ignored the requested name entirely and
/// returned the first value it found passed every arm. Here all of them live in
/// ONE file and each is asked for by name, so a parser that answers from
/// position rather than from the name gets twenty-two answers wrong.
struct GrammarShape: Sendable, CustomStringConvertible {
    let named: String
    /// The variable this shape defines, unique across the file.
    let name: String
    /// The line, verbatim, including its own terminator.
    let line: String
    /// What resolving `name` must produce.
    let value: String
    var description: String { named }
}

private let secret = CredentialPayload.fromFile

/// Every shape, each under its own name and each with its own value.
///
/// The values differ from one another deliberately: with distinct names AND
/// distinct values, a build that returns the file's first value for every
/// request fails twenty-one arms rather than passing them all.
private let grammarShapes: [GrammarShape] = [
    GrammarShape(named: "a plain assignment", name: "RED_PLAIN",
                 line: "RED_PLAIN=\(secret)-plain\n", value: "\(secret)-plain"),
    GrammarShape(named: "an export prefix", name: "RED_EXPORT",
                 line: "export RED_EXPORT=\(secret)-export\n", value: "\(secret)-export"),
    GrammarShape(named: "an export prefix separated by a tab", name: "RED_EXPORT_TAB",
                 line: "export\tRED_EXPORT_TAB=\(secret)-tab\n", value: "\(secret)-tab"),
    // Step 7 is `export` followed by AT LEAST ONE space or tab. More than one is
    // still layout, and is still stripped.
    GrammarShape(named: "an export prefix with two spaces after it", name: "RED_EXPORT_WIDE",
                 line: "export  RED_EXPORT_WIDE=\(secret)-wide\n", value: "\(secret)-wide"),
    // Step 9: layout is trimmed around the name and around the STILL-QUOTED
    // value. ASCII space and tab and nothing else — a Unicode-aware trim would
    // eat credential bytes.
    GrammarShape(named: "layout around the name and the value", name: "RED_LAYOUT",
                 line: "  \tRED_LAYOUT \t = \t\(secret)-layout  \t\n", value: "\(secret)-layout"),
    GrammarShape(named: "a matching double-quote pair", name: "RED_QUOTED",
                 line: "RED_QUOTED=\"\(secret)-quoted\"\n", value: "\(secret)-quoted"),
    // The supported quotes are ASCII double and single, THOSE TWO AND NO OTHERS,
    // so every rule the double-quoted form obeys the single-quoted one obeys.
    GrammarShape(named: "a matching single-quote pair", name: "RED_SINGLE",
                 line: "RED_SINGLE='\(secret)-single'\n", value: "\(secret)-single"),
    // Step 11, and the order is the whole of it: strip the pair, do NOT trim the
    // interior again. `trim-then-unquote` and `unquote-then-trim` disagree here
    // and only one of them keeps the user's secret intact. Measured: a trailing
    // space and a trailing tab both survive to the wire, so this is observable.
    GrammarShape(named: "a double-quoted interior that keeps its spaces", name: "RED_SPACED",
                 line: "RED_SPACED = \" \(secret)-spaced \" \n", value: " \(secret)-spaced "),
    GrammarShape(named: "a single-quoted interior that keeps its tabs", name: "RED_TABBED",
                 line: "RED_TABBED = '\t\(secret)-tabbed\t' \n", value: "\t\(secret)-tabbed\t"),
    // Round three's finding 12. `TOKEN="` has a first byte and a last byte that
    // are the same quote, and no pair between them.
    GrammarShape(named: "a lone double quote, which is a one-character secret",
                 name: "RED_LONE_DOUBLE", line: "RED_LONE_DOUBLE=\"\n", value: "\""),
    GrammarShape(named: "a lone single quote, which is a one-character secret",
                 name: "RED_LONE_SINGLE", line: "RED_LONE_SINGLE='\n", value: "'"),
    // ONE MATCHING pair. These two are both supported and they do not match each
    // other, so there is no pair here and every byte is value.
    GrammarShape(named: "a double quote opened and a single quote closed",
                 name: "RED_MISMATCHED", line: "RED_MISMATCHED=\"\(secret)-mixed'\n",
                 value: "\"\(secret)-mixed'"),
    // "And no others": a backtick pair is not a quote pair.
    GrammarShape(named: "a backtick pair, which is not a supported quote", name: "RED_BACKTICK",
                 line: "RED_BACKTICK=`\(secret)-tick`\n", value: "`\(secret)-tick`"),
    GrammarShape(named: "a value containing an equals sign", name: "RED_EQUALS",
                 line: "RED_EQUALS=a=\(secret)-eq\n", value: "a=\(secret)-eq"),
    GrammarShape(named: "a hash immediately after the equals", name: "RED_HASH",
                 line: "RED_HASH=#\(secret)-hash\n", value: "#\(secret)-hash"),
    GrammarShape(named: "something that looks like a trailing comment", name: "RED_TRAILING",
                 line: "RED_TRAILING=\(secret)-tail # rotate-me\n",
                 value: "\(secret)-tail # rotate-me"),
    GrammarShape(named: "something that looks like an interpolation", name: "RED_INTERP",
                 line: "RED_INTERP=${OTHER}-\(secret)\n", value: "${OTHER}-\(secret)"),
    // Step 5 strips AT MOST ONE terminal CR, so the second one is value.
    GrammarShape(named: "a CRLF line ending", name: "RED_CRLF",
                 line: "RED_CRLF=\(secret)-crlf\r\n", value: "\(secret)-crlf"),
    // A value carrying CR or LF is MALFORMED, and those files live in
    // `unsendableShapes` below rather than here. See the comment on that table.
    GrammarShape(named: "a name at exactly the 256-character bound",
                 name: String(repeating: "A", count: 256),
                 line: "\(String(repeating: "A", count: 256))=\(secret)-longname\n",
                 value: "\(secret)-longname"),
    GrammarShape(named: "the last line, with no trailing newline at all", name: "RED_LAST",
                 line: "RED_LAST=\(secret)-last", value: "\(secret)-last"),
]

/// The whole file the batched arm plants: a BOM at offset zero, comments, blank
/// lines, and every shape above.
private let wholeGrammarFile: String =
    "\u{FEFF}# a comment, and the byte-order mark before it is stripped at offset zero only\n"
    + "\n \t \n"
    + "   \t# a comment indented with layout\n"
    + grammarShapes.map(\.line).joined()

/// A file holding one impeccable assignment and one value a credential could
/// never be transmitted as.
///
/// **These get a file of their own, and finding out why was worth the detour.**
/// They began as two rows in the batched table above, and with them there the
/// transactional rule bit: one malformed line makes the WHOLE source malformed,
/// so preflight refused, cowork never started, and all twenty-two arms failed
/// reporting "line 23" — which tells a reader nothing about the shape they were
/// looking at. Batching is what made that visible, and the test it forced is
/// better than the one it replaced.
///
/// **Measured on Foundation, and it is why this is a refusal rather than a
/// transmission.** `URLRequest.setValue` does not fail on a CR or an LF inside a
/// header value — it silently DISCARDS the assignment and leaves whatever header
/// was there before it standing:
///
/// ```
///   setValue("Bearer abc \t")   → stored: "Bearer abc \t"
///   setValue("Bearer a<CR>b")   → stored: "Bearer abc \t"   ← the PREVIOUS one
///   setValue("Bearer a<LF>b")   → stored: "Bearer abc \t"   ← still the previous
/// ```
///
/// So a value carrying either byte cannot reach a provider at all, and a build
/// that resolved one would send something other than what the user configured,
/// with no failure anywhere to reveal it. Clause 17 makes it `malformed`.
///
/// Each file pairs the offending line with a perfectly good assignment UNDER THE
/// REQUESTED NAME, so one arm proves two rules against each other: the CR rule,
/// and the transactional rule that stops the good line answering anyway.
///
/// The trailing SPACE and TAB shapes above are the opposite case and stay
/// exactly as they are: both were measured surviving to the wire intact.
/// A NAMED STRUCT rather than a tuple, and that is not a matter of style.
///
/// This table was `[(named: String, file: String)]` and the test took ONE
/// parameter of that tuple type. Swift Testing DESTRUCTURES a tuple argument
/// into separate parameters, so the arity never matched, the test was never
/// registered, and it reported "No result" — which from any distance reads
/// exactly like a pass. `GrammarShape` and `BrokenFile` are structs in this same
/// slice, and both ran.
struct UnsendableShape: Sendable, CustomStringConvertible {
    let named: String
    let file: String
    var description: String { named }
}

private let unsendableShapes: [UnsendableShape] = [
    // Step 5 strips at most ONE terminal CR, so the second one is value — and a
    // value is the one thing it must not be.
    UnsendableShape(named: "two terminal carriage returns",
                    file: "\(CredentialPayload.reference)=\(secret)\n"
                        + "RED_CR_OTHER=x-twocr\r\r\n"),
    // Not terminal at all, so nothing strips it.
    UnsendableShape(named: "a carriage return in the middle of a value",
                    file: "\(CredentialPayload.reference)=\(secret)\n"
                        + "RED_CR_OTHER=x\r-midcr\n"),
    // A lone CR with no LF after it anywhere: `\r` is not a line terminator in
    // this grammar (step 5 splits on LF), so this is one line whose value has a
    // CR in the middle and a CR at the end.
    UnsendableShape(named: "a lone carriage return with no line feed",
                    file: "\(CredentialPayload.reference)=\(secret)\n"
                        + "RED_CR_OTHER=x\r-lonecr\r"),
    // NO LF CASE, deliberately. There is no continuation syntax (clause 18), so
    // an LF always ends the line and a value can never contain one — a fixture
    // claiming to stage it would really be staging "a second line with no `=`",
    // which is a different refusal, already covered next door.
]

/// Files that parse perfectly and define nothing the reference can use.
private let absentShapes: [String] = [
    // Step 12: an empty result after all of it is ABSENCE, matching what
    // `EnvironmentCredentials` already does with an empty variable.
    "\(CredentialPayload.reference)=\n",
    // `TOKEN=""` is the empty string and therefore absent — the other half of
    // the two-byte rule that makes `TOKEN="` a one-character secret.
    "\(CredentialPayload.reference)=\"\"\n",
    "\(CredentialPayload.reference)=''\n",
    // Layout only, trimmed away at step 9.
    "\(CredentialPayload.reference)=   \t \n",
    // A file with nothing in it at all. Not a fault — a file that defines
    // nothing defines this name too.
    "",
    // A perfectly valid file that simply does not mention this name. The
    // requested name is what selects a value, so somebody else's assignment is
    // not an answer.
    "OTHER_NAME_032=\(secret)-somebody-elses\nANOTHER_NAME_032=\(secret)-also-not-yours\n",
]

/// The journey for `credential.source.the_grammar_is_an_ordered_pipeline`.
///
/// Clause 17 specifies the parser as twelve ordered steps because the transforms
/// do not commute: trim-then-unquote and unquote-then-trim disagree about
/// `TOKEN = " abc " `. Clause 18 removes two rules the parser had no fact by
/// which to enforce — every byte after the first `=` is value, `#`, `$`, `{` and
/// `}` included, and nothing is expanded or stripped. Clause 14 step 7 then says
/// the answer is the REQUESTED NAME's value, or absent.
///
/// ```
///   ONE FILE, TWENTY-TWO NAMES, TWENTY-TWO PROVIDERS, ONE COWORK PROCESS
///     each provider references a different name; each request is checked
///     for that name's own value. A parser that answered from POSITION
///     rather than from the name fails twenty-one of them
///
///   THE SHAPES WITH TEETH
///     TOKEN="            the one-character secret `"`, because the pair is
///                        stripped only at two bytes or more. `TOKEN='` is
///                        the same: the supported quotes are ASCII double
///                        and single, those two and no others
///     TOKEN = " abc "    the interior keeps its spaces. Measured: trailing
///                        space and tab both survive to the wire
///     TOKEN=abc<CR><CR>  one terminal CR is stripped and the other is value
///     TOKEN=a=b          the FIRST `=` splits
///     TOKEN=#abc         value. TOKEN=${OTHER} value. Nothing is expanded
/// ```
@Suite
struct TheGrammarIsAnOrderedPipelineJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "grammar",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer),
                                    servingUpTo: grammarShapes.count)
        try endpoint.start()
    }

    /// One provider per shape, each referencing that shape's own name.
    private func providers() -> String {
        grammarShapes.enumerated().map { index, shape in
            """
            [provider.p\(index)]
            base_url = "http://127.0.0.1:\(endpoint.port)"
            kind = "openai_compatible"
            credential = "env:\(shape.name)"

            """
        }.joined()
    }

    @Test func `every shape resolves under its own name, from one file`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port, credential: nil,
                                                      extraRows: providers())
        try stage.plantCredentialFile(wholeGrammarFile)

        // One session, one cowork, one dispatch per shape. Batched deliberately:
        // twenty-two processes would measure the same rule twenty-two times and
        // buy nothing but minutes and flakes.
        var steps: [([Int: [String: Any]]) -> Message] = [{ _ in .initialize }, { _ in .initialized }]
        for (index, _) in grammarShapes.enumerated() {
            let request = 2 + index * 2
            steps.append { _ in
                .call(id: request, "dispatch_start", ["intent": "a journey dispatch", "task": CredentialPayload.task,
                                                "backend": "p\(index)/qwen",
                                                "workspace": NSNull()])
            }
            steps.append { replies in
                .call(id: request + 1, "dispatch_wait", ["id": identifier(replies[request]),
                                                "timeout_seconds": 20])
            }
        }
        let replies = try converse(steps, environment: environment)
        let sent = endpoint.received

        for (index, shape) in grammarShapes.enumerated() {
            let reply = replies[2 + index * 2] ?? [:]
            #expect(reply.isError == false, """
            `\(shape.named)` was not read as an assignment at all: \(reply.text.prefix(300))
            """)
            // Matched against the RAW bytes with the header's own terminator, so
            // a value whose own spaces or tabs are part of the secret is compared
            // exactly rather than through a parser that trims them again.
            #expect(sent.contains("Bearer \(shape.value)\r\n"), """
            `\(shape.name)` (\(shape.named)) must resolve to exactly `\(shape.value)`, and no \
            request carried it. A build answering from the file's FIRST assignment rather than \
            from the requested name looks exactly like this.
            """)
        }
        #expect(canaryIsAbsent)
    }

    @Test func `the requested name selects its own value and no other`() throws {
        // The sharpest form, on its own so it cannot be lost in the batch: the
        // requested name is the LAST assignment, and a conspicuous decoy sits on
        // line one. A parser answering from position sends the decoy.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let decoy = "sk-red-FIRST-LINE-DECOY-032g"
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredentialFile("""
        DECOY_FIRST_032=\(decoy)
        DECOY_SECOND_032=\(decoy)-again
        \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
        """)

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, "\(answer.reply.text.prefix(400))")
        #expect(endpoint.received.contains("Bearer \(CredentialPayload.fromFile)\r\n"), """
        the requested name's own value never travelled: \(endpoint.request.summary)
        """)
        #expect(!endpoint.received.contains(decoy), """
        A VALUE FROM ANOTHER LINE TRAVELLED. The answer is the REQUESTED NAME's value (clause 14 \
        step 7) — a file's first assignment is not an answer to a question about a different \
        name: \(endpoint.request.summary)
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: unsendableShapes)
    func `a value carrying a carriage return is malformed and takes the good line with it`(
        shape: UnsendableShape
    ) throws {
        // TWO RULES PROVING EACH OTHER IN ONE ARM. The offending value is on the
        // second line; the FIRST line is a perfectly good assignment under the
        // requested name. So this fails a build that resolves an untransmittable
        // credential, AND a build that answers from the good line while never
        // reaching the bad one.
        //
        // Planted after the handshake, for the reason every fault arm is:
        // a malformed file at start-up is one preflight refuses to serve on.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialFile(shape.file)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.malformed], """
        `\(shape.named)` answered \(outcomesNamed(in: answer.reply.text)). It is `malformed`: \
        the byte cannot travel in a header, so resolving it would authorise with something other \
        than the configured credential: \(answer.reply.text.prefix(400))
        """)
        #expect(!endpoint.received.contains(secret), """
        THE GOOD ASSIGNMENT ON LINE ONE RESOLVED ANYWAY. One malformed line makes the whole \
        source malformed — a reader that answered before reaching line two would send this value \
        out of a file cowork had not finished validating: \(endpoint.request.summary)
        """)
        #expect(endpoint.received.isEmpty, """
        something was sent for a source that is malformed. Foundation would have dropped a \
        header carrying a CR and left the request holding whatever was there before it: \
        \(endpoint.received.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test(arguments: absentShapes)
    func `a file that defines nothing usable is absence rather than a credential`(
        file: String
    ) throws {
        // Otherwise cowork sends an empty bearer token and blames the provider
        // for rejecting it — and a file holding somebody else's names is not a
        // fault of the source either.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredentialFile(file)

        let answer = try credentialDispatch(in: environment)

        #expect(answer.reply.isError, """
        a value that is empty after all twelve steps was resolved as a credential: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.absent], """
        this file answered \(outcomesNamed(in: answer.reply.text)). It is ABSENCE — the file \
        parses perfectly and defines nothing this reference can use, which is not a fault of \
        the source: \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.received.isEmpty, """
        an empty bearer token, or somebody else's value, was sent: \
        \(endpoint.received.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_grammar_is_an_ordered_pipeline
