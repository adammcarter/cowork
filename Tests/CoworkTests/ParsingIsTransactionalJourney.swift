//: @use-case:credential.source.parsing_is_transactional
import Foundation
import Testing

/// One file the parser must refuse whole, and what is wrong with it.
struct BrokenFile: Sendable, CustomStringConvertible {
    let named: String
    let bytes: Data
    var description: String { named }

    init(_ named: String, _ text: String) {
        self.named = named
        bytes = Data(text.utf8)
    }

    init(_ named: String, bytes: Data) {
        self.named = named
        self.bytes = bytes
    }
}

private let name = CredentialPayload.reference

private let brokenFiles: [BrokenFile] = [
    BrokenFile("a line that is neither comment, blank nor assignment",
               "\(name)=\(CredentialPayload.fromFile)\nthis line has no equals sign\n"),
    // Two answers to one question. The TOML reader already refuses a duplicate
    // key, and a credential file has less excuse than a config file does.
    BrokenFile("a duplicate name",
               "\(name)=first\n\(name)=second\n"),
    // The seen-name set is maintained right AFTER name validation and BEFORE
    // empty-value collapse (clause 17), so this is a duplicate rather than one
    // assignment quietly disappearing and the other being accepted.
    BrokenFile("an empty assignment followed by a good one",
               "\(name)=\n\(name)=\(CredentialPayload.fromFile)\n"),
    // The shared validator: [A-Za-z_][A-Za-z0-9_]*.
    BrokenFile("a name that starts with a digit",
               "\(name)=\(CredentialPayload.fromFile)\n1BAD=x\n"),
    BrokenFile("a name containing a hyphen",
               "\(name)=\(CredentialPayload.fromFile)\nA-B=x\n"),
    BrokenFile("a name containing a space",
               "\(name)=\(CredentialPayload.fromFile)\nA B=x\n"),
    // Step 4 strips a BOM at byte offset ZERO only, so each of these is part of
    // a name — and none of those names validates.
    //
    // THREE POSITIONS RATHER THAN ONE, because the implementer found the bug
    // this table did not: `String(bytes:encoding:.utf8)` SILENTLY STRIPS A
    // LEADING BOM, so a parser that decodes per LINE loses the mark at the start
    // of any line and the name then validates, while a parser that decodes the
    // whole file loses it only at byte 0, which is correct. A bug found by an
    // implementer and pinned by nothing is a bug that comes back.
    BrokenFile("a byte-order mark starting a later line's name",
               "\(name)=\(CredentialPayload.fromFile)\n\u{FEFF}OTHER=x\n"),
    BrokenFile("a byte-order mark inside a name",
               "\(name)=\(CredentialPayload.fromFile)\nOT\u{FEFF}HER=x\n"),
    BrokenFile("a byte-order mark at the end of a name",
               "\(name)=\(CredentialPayload.fromFile)\nOTHER\u{FEFF}=x\n"),
    // THE LENGTH BOUND, IN THE FILE. Every other invalid-name fixture here
    // violates the SHAPE, so the parser's use of the 256-character bound — the
    // half of clause 16 that says ONE validator serves both readers — is
    // otherwise unpinned on this side of the seam.
    BrokenFile("a name one character past the 256 bound",
               "\(name)=\(CredentialPayload.fromFile)\n"
               + String(repeating: "B", count: 257) + "=x\n"),
    // An assignment with no name at all: `=value` splits on the first `=` and
    // leaves nothing to validate.
    BrokenFile("an assignment with an empty name",
               "\(name)=\(CredentialPayload.fromFile)\n=orphaned-value-032\n"),
    // Step 2, before UTF-8 validation and before anything is split.
    BrokenFile("a NUL byte", bytes: {
        var bytes = Data("\(name)=\(CredentialPayload.fromFile)\nOTHER=".utf8)
        bytes.append(0x00)
        bytes.append(Data("x\n".utf8))
        return bytes
    }()),
    BrokenFile("bytes that are not UTF-8", bytes: {
        var bytes = Data("\(name)=\(CredentialPayload.fromFile)\nOTHER=".utf8)
        bytes.append(contentsOf: [0xFF, 0xFE, 0x80])
        bytes.append(Data("\n".utf8))
        return bytes
    }()),
]

/// The journey for `credential.source.parsing_is_transactional`.
///
/// Clause 17, and round three's finding 7 is why it is a clause at all: a
/// per-line pipeline with no commit rule lets a streaming implementation return
/// the value on line one and never see the broken line two, while a whole-file
/// implementation refuses — both obeying the same prose.
///
/// ```
///   EVERY LINE IS VALIDATED, and the duplicate-name invariant checked
///   ACROSS ALL OF THEM, before ANY value is returned
///
///   so   GOOD=<secret>          line 1, perfectly valid
///        <a line with no `=`>   line 2
///   is   MALFORMED, and the secret on line 1 never resolves
/// ```
///
/// Every arm here plants its file after cowork is serving, for the reason
/// clause 13 gives: a malformed file at start-up is one preflight refuses to
/// serve on, so resolution is where its answer can be read.
@Suite
struct ParsingIsTransactionalJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "transactional",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test(arguments: brokenFiles)
    func `one broken line makes the whole source malformed`(file: BrokenFile) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialBytes(file.bytes)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.malformed], """
        `.env` holding \(file.named) answered \(outcomesNamed(in: answer.reply.text)): \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a valid assignment above a broken line never resolves`() throws {
        // The claim a per-line reader cannot make. The secret is on line one,
        // it is perfectly valid, and it must not travel.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialFile("""
            \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
            # everything above this line is impeccable
            this line is neither comment, blank nor assignment
            """)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(answer.reply.isError, """
        the value on line one was returned and the broken line below it never looked at: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.malformed],
                "\(answer.reply.text.prefix(400))")
        #expect(endpoint.received.isEmpty, """
        the task travelled carrying a value read out of a file cowork had not finished \
        validating: \(endpoint.received.prefix(400))
        """)
        #expect(!endpoint.received.contains(CredentialPayload.fromFile),
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.parsing_is_transactional
