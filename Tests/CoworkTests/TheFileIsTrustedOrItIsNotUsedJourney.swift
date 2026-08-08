//: @use-case:credential.source.the_file_is_trusted_or_it_is_not_used
import Foundation
import Testing

/// The journey for `credential.source.the_file_is_trusted_or_it_is_not_used`.
///
/// Clause 11 is an EXACT predicate, and clause 6 narrows the ACL half of it to
/// the only rule a measurement supports:
///
/// ```
///   TRUSTED     the effective UID owns it · a regular file · owner read
///               present · owner execute ABSENT · no group or other bit at
///               all · no ACL entry GRANTING another party a right
///   SO          0400 and 0600 are trusted and 0700 is not — owner write is
///               permitted, owner execute is not
///   AND         a DENY-only ACL entry is permitted, because it removes
///               authority rather than conferring it
/// ```
///
/// **The deny case is measured, not argued.** Round five of the design proposed
/// refusing any extended ACL at all as the exact, testable rule. Measured on
/// macOS on 2026-08-08, the default home directory carries exactly one entry —
/// `group:everyone deny delete` — so that rule would refuse the default
/// installation over an entry that makes it safer. This suite stages the
/// measured entry on the credential file itself and requires the value to
/// resolve through it.
///
/// The refusals live in `ASourceFaultIsNeverAnAbsentCredentialJourney`; what is
/// here is the other half, without which every one of them would pass on a build
/// that trusted nothing at all.
@Suite
struct TheFileIsTrustedOrItIsNotUsedJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "trust",
                                    replying: completionResponse(
                                        saying: CredentialPayload.answer))
        try endpoint.start()
    }

    @Test(arguments: [0o400, 0o600])
    func `a mode with nothing but owner read and write is trusted`(mode: Int) throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredential(mode: mode)

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        a mode-0\(String(mode, radix: 8)) file was refused. Owner write is PERMITTED, so both \
        the read-only file a careful user writes and the 0600 file every tool creates must \
        work: \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)",
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `a deny-only ACL entry is permitted`() throws {
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        try stage.plantCredential(mode: 0o600)
        try stage.giveCredentialFileTheACL("group:everyone deny delete")

        let answer = try credentialDispatch(in: environment)

        #expect(!answer.reply.isError, """
        a mode-0600 file carrying exactly the entry a default macOS home carries — \
        `group:everyone deny delete` — was refused. A deny entry confers nothing, and refusing \
        it refuses the default installation over something that makes it safer: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.request["Authorization"] == "Bearer \(CredentialPayload.fromFile)",
                "\(endpoint.request.summary)")
        #expect(canaryIsAbsent)
    }

    @Test func `an ACL granting another party is refused though the mode is perfect`() throws {
        // The other side of the same rule, and the mode is IDENTICAL to the
        // trusted case above: nothing but ACL inspection can tell them apart.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")
        let environment = try stage.credentialStation(port: endpoint.port)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredential(mode: 0o600)
            try self.stage.giveCredentialFileTheACL("group:everyone allow read")
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.untrusted], """
        a file whose mode is a perfect 0600 and whose ACL hands `everyone` a read of the secret \
        answered \(outcomesNamed(in: answer.reply.text)): \(answer.reply.text.prefix(400))
        """)
        #expect(endpoint.received.isEmpty, """
        the task was transmitted using a credential read out of a file another party can read. \
        The gate is before any network task can carry the body: \(endpoint.received.prefix(400))
        """)
        #expect(endpoint.isUp, """
        the stub's one connection was consumed, so something reached it and then said nothing — \
        a connection opened is a disclosure the refusal was supposed to come before.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.the_file_is_trusted_or_it_is_not_used
