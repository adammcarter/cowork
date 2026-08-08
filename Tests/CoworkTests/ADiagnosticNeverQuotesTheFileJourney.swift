//: @use-case:credential.source.a_diagnostic_never_quotes_the_file
import Foundation
import Testing

/// The journey for `credential.source.a_diagnostic_never_quotes_the_file`.
///
/// Round one, finding 9. ADR 006 clause 7 redacts KNOWN credential bytes, and
/// bytes on a malformed line are not yet known to be a credential — so the
/// redaction that protects a resolved secret cannot protect this one. Clause 19
/// answers it by never quoting the file at all:
///
/// ```
///   A PARSE FAILURE CARRIES     the path · the line NUMBER · the structural
///                               fault
///   AND NEVER                   the line · a candidate value · a name that
///                               has not validated
///   AND THE FILE                is read and never written, and never copied
///                               into a record, transcript or capability row
/// ```
///
/// The fixture puts a conspicuous secret on the malformed line, under a name
/// that does not validate, so both halves are findable if either leaks.
@Suite
struct ADiagnosticNeverQuotesTheFileJourney {
    private let stage: JourneyStage

    /// A name the shared validator refuses, so it is a name cowork may not
    /// repeat back.
    private static let unvalidatedName = "1BAD_NAME_032c"

    /// Line 1 is impeccable. Line 4 is the fault, and it carries both a name
    /// that never validates and a secret nobody has established is one.
    private static let file = """
    \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
    # a comment, so the line number cannot be guessed from the fault alone

    \(unvalidatedName)=\(CredentialPayload.onAMalformedLine)
    """

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a parse failure names the path and the line number and nothing else`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialFile(Self.file)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.malformed],
                "\(answer.reply.text.prefix(400))")
        #expect(namesTheCredentialFile(answer.reply.text, stage), """
        the refusal does not name the file, so an operator holding several stations cannot tell \
        which one to open: \(answer.reply.text.prefix(400))
        """)
        // The spelling is RED's; the ADR requires a line NUMBER and says nothing
        // about the words around it. `line 4` is greppable and is the shape
        // every other tool on the machine uses.
        #expect(answer.reply.text.contains("line 4"), """
        the refusal carries no line number, so the fault is somewhere in a file cowork will not \
        quote — which is a diagnostic nobody can act on: \(answer.reply.text.prefix(400))
        """)
        #expect(!answer.reply.text.contains(CredentialPayload.onAMalformedLine), """
        THE SECRET ON THE MALFORMED LINE IS IN THE DIAGNOSTIC. It is not yet known to be a \
        credential, which is exactly why redaction cannot save it: \(answer.reply.text.prefix(400))
        """)
        #expect(!answer.reply.text.contains(Self.unvalidatedName), """
        the refusal repeats a name that never validated. A name is quoted only once it has \
        validated, because an invalid one is an arbitrary run of bytes out of the file: \
        \(answer.reply.text.prefix(400))
        """)
        for line in Self.file.split(separator: "\n") where line.count > 3 {
            #expect(!answer.reply.text.contains(line), """
            the refusal quotes a line of the file back: `\(line)`. Never the line, never a \
            candidate value — the fault is structural and says so in cowork's own words: \
            \(answer.reply.text.prefix(400))
            """)
        }
        #expect(canaryIsAbsent)
    }

    @Test func `nothing from the file is written down anywhere`() throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialFile(Self.file)
        }, in: environment)
        let store = everythingUnder(environment["COWORK_RECORDS"] ?? "")

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(!store.contains(CredentialPayload.onAMalformedLine), """
        the secret from the malformed line reached the records root. The file is read and never \
        copied into a record, transcript or capability row.
        """)
        #expect(!store.contains(CredentialPayload.fromFile), """
        the VALID value from line one reached the records root. Nothing was resolved — the \
        parse refused the whole file — so nothing had any business being written down.
        """)
        #expect(!store.contains(Self.unvalidatedName),
                "a name that never validated reached the records root.")
        // The file is READ and never written. A build that "repaired" it, or
        // rewrote it with the offending line removed, would be a build that
        // edits the user's secrets.
        let after = try String(contentsOf: stage.credentialFile, encoding: .utf8)
        #expect(after == Self.file, """
        the credential file's own bytes changed. Cowork is a reader of this file and nothing \
        else.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.a_diagnostic_never_quotes_the_file
