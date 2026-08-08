//: @use-case:credential.source.a_source_fault_is_never_an_absent_credential
import Foundation
import Testing

/// The journey for
/// `credential.source.a_source_fault_is_never_an_absent_credential`.
///
/// **This is why ADR 032 exists.** `Provider.resolvedCredential` throws
/// `credentialMissing` the instant a lookup returns nil, so a key that is
/// present on disk and merely unreachable is reported by cowork, in cowork's own
/// words, as *missing*. Adding a second source without changing that seam would
/// extend the same false statement to a file that is unreadable, untrusted or
/// malformed (clause 11, and the design's round-one finding 3).
///
/// ```
///   ELEVEN STAGINGS, ONE ANSWER EACH
///     six permission and ACL violations  → untrusted
///     a mode-0000 file                   → UNAVAILABLE, and the difference
///                                          is the point: "I could not read
///                                          it" is not "it is not to be
///                                          trusted", and only one of them
///                                          is about the file
///     a symlink, a pipe, a directory     → untrusted
///     one byte past the ceiling          → oversized
///     a line that assigns nothing        → malformed
///   AND NONE OF THEM IS ABSENT
/// ```
///
/// Every staging appears AFTER cowork is already serving. That is not a
/// contrivance: a fault present at start-up is one preflight refuses to serve on
/// (clause 13), so letting the file appear later is the only way to observe what
/// RESOLUTION says — and clause 12 makes it a supported case, because authority
/// lives at resolution and a file that appears later is governed like any other.
@Suite
struct ASourceFaultIsNeverAnAbsentCredentialJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test(arguments: StagedFault.allCases)
    func `a source fault answers as itself and never as an absent credential`(
        fault: StagedFault
    ) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({ try fault.stage(self.stage) },
                                                          in: environment)

        #expect(answer.planting == nil,
                "the journey could not stage \(fault.staged): \(String(describing: answer.planting))")
        #expect(answer.reply.isError, """
        a dispatch whose credential could not be resolved was ADMITTED. `.env` was \
        \(fault.staged): \(answer.reply.text.prefix(400))
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [fault.outcome], """
        `.env` was \(fault.staged), so the one answer is `\(fault.outcome)`. Cowork stated \
        \(outcomesNamed(in: answer.reply.text)): \(answer.reply.text.prefix(400))
        """)
        #expect(!answer.reply.text.contains(CredentialSource.absent), """
        a source fault was reported as an ABSENT credential. `.env` was \(fault.staged) — the \
        key is on the machine and cowork could not use it, which is a different statement and a \
        different fix: \(answer.reply.text.prefix(400))
        """)
        #expect(!answer.reply.text.contains(CredentialSource.todaysAbsentWording), """
        the refusal still says "\(CredentialSource.todaysAbsentWording)" about a file that is \
        \(fault.staged). That is the sentence ADR 032 was written to stop cowork saying: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a file the effective uid does not own is untrusted`() throws {
        // OWNERSHIP, staged without root — round three's finding 4, which v3
        // dropped by accident while the outcome table still said a wrong owner
        // is untrusted.
        //
        // A hard link to `/etc/openldap/DB_CONFIG.example`: root-owned, mode
        // 0600, a shipped EXAMPLE file with nothing sensitive in it. Every
        // clause of the trust predicate holds EXCEPT effective-UID ownership,
        // so this is the only fixture in the slice that isolates it — and the
        // discriminator cuts both ways. A build that checks ownership answers
        // `untrusted`; a build that skipped it reaches a read it has no
        // permission for and answers `unavailable`, which is a claim about the
        // resolver rather than about a file belonging to somebody else.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialOwnedByAnotherAccount()
        }, in: environment)

        // NOT RUN is reported as itself. A machine that restricts hard links to
        // files the caller does not own cannot stage this, and saying so beats
        // an obscure failure that reads like a defect in cowork.
        if let blocked = answer.planting {
            Issue.record("ownership could not be staged on this machine — \(blocked)")
            return
        }
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.untrusted], """
        a `.env` owned by root, at mode 0600, answered \(outcomesNamed(in: answer.reply.text)). \
        `unavailable` here means ownership was never checked and the READ is what failed — the \
        file is perfectly readable by its owner, and its owner is not this account: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a named pipe is answered rather than waited on`() throws {
        // A FIFO at 0600 passes every mode test there is. Opened without
        // `O_NONBLOCK` it waits for a writer that is never coming, and the
        // credential path is wedged for the life of the process — a hang, not a
        // refusal, and no caller can tell it from a slow provider.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let began = Date()
        let answer = try credentialDispatchAfterPlanting({ try self.stage.plantCredentialFIFO() },
                                                          in: environment)
        let took = Date().timeIntervalSince(began)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(!answer.reply.isEmpty, """
        no answer came back inside the client's deadline, which is what opening a FIFO without \
        O_NONBLOCK looks like from out here. It took \(Int(took))s.
        """)
        #expect(took < 15, """
        the answer took \(Int(took))s. A credential path that waits on a pipe with no writer is \
        a dispatch nobody can distinguish from a provider taking its time.
        """)
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.untrusted], """
        a named pipe answered \(outcomesNamed(in: answer.reply.text)): \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.a_source_fault_is_never_an_absent_credential
