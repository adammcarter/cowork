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

    @Test func `a file this account cannot open is unavailable, never absent`() throws {
        // A hard link to `/etc/openldap/DB_CONFIG.example`: root-owned, mode
        // 0600, a shipped EXAMPLE file with nothing sensitive in it. It is the
        // closest this machine can get to a `.env` belonging to somebody else.
        //
        // ⚠ IT ANSWERS `unavailable` AND NOT `untrusted`, AND THAT IS RIGHT.
        // A root-owned mode-0600 file cannot be opened by this account at all,
        // so cowork never acquires a descriptor and never establishes anything
        // about the object. Clause 11 puts the predicate ON THE DESCRIPTOR THAT
        // IS READ: answering `untrusted` would be cowork asserting a property of
        // a file it could not look at, and reaching ownership from a path-level
        // `stat` instead would reintroduce the exact check-then-use race the
        // descriptor predicate exists to remove.
        //
        // ⚠ AND THE CONSEQUENCE, WHICH BELONGS AT SIGN-OFF RATHER THAN HERE.
        // On a single-account machine, effective-UID ownership CANNOT BE
        // ISOLATED. Anything unowned that cowork CAN open necessarily carries a
        // group or other bit, which makes it untrusted for a different reason;
        // anything unowned it cannot open answers `unavailable` before ownership
        // is ever consulted. The ownership clause of the trust predicate
        // therefore ships on CODE REVIEW rather than on a test — and this arm
        // pins the honest half, which is the half the whole ADR is for: a file
        // cowork could not use is never reported as a key nobody set.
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
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.unavailable], """
        a `.env` this account cannot open answered \(outcomesNamed(in: answer.reply.text)). \
        `unavailable` is the honest answer — cowork never got a descriptor, so it established \
        nothing about the file — and `untrusted` would be a claim about an object it could not \
        look at: \(answer.reply.text.prefix(400))
        """)
        // The claim this arm is really here for, and the one that survives the
        // ownership gap above: whatever cowork could not do, it does not report
        // it as the reference naming nothing.
        #expect(!answer.reply.text.contains(CredentialSource.absent), """
        a file that is demonstrably on this machine came back as an ABSENT credential: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(!answer.reply.text.contains(CredentialSource.todaysAbsentWording), """
        the refusal says "\(CredentialSource.todaysAbsentWording)" about a file that exists and \
        that cowork simply could not open: \(answer.reply.text.prefix(400))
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
