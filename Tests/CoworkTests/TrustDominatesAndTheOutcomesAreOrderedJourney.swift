//: @use-case:credential.source.trust_dominates_and_the_outcomes_are_ordered
import Foundation
import Testing

/// The journey for
/// `credential.source.trust_dominates_and_the_outcomes_are_ordered`.
///
/// Five names are not a partition. Round three of the design found an oversized
/// file that was ALSO group-readable satisfying two of them with nothing saying
/// which wins, and clause 14 answers it with an evaluation order rather than
/// with more words:
///
/// ```
///   0  the pinned directory's trust      violation → untrusted
///   1  acquire the entry                 no entry → absent · symlink →
///                                        untrusted · anything else →
///                                        UNAVAILABLE
///   2  metadata                          failure → unavailable
///   3  the trust predicate               any number of violations → ONE
///                                        untrusted
///   4  size                              → oversized
///   5  the bounded read                  → unavailable · oversized
///   6  parse the WHOLE file              → malformed
///   7  the requested name                → its value, or absent
/// ```
///
/// **Trust dominates**, because the earlier question is the more serious one and
/// because a reader should never have to ask which of two answers they got. Each
/// arm below stages two faults at once and pins which one is answered.
@Suite
struct TrustDominatesAndTheOutcomesAreOrderedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Two faults at once, and the step of the order that must win.
    ///
    /// Internal rather than private, because it is the parameter type of a test
    /// function and a test function may not be less visible than its own
    /// arguments.
    enum Both: String, CaseIterable, Sendable {
        /// Round three's own example. Step 3 beats step 4.
        case untrustedAndOversized
        /// Step 3 beats step 6, and by a wide margin — a malformed file that is
        /// also group-readable must never send anyone looking at its grammar.
        case untrustedAndMalformed
        /// Step 4 beats step 6: the ceiling is decided before the bytes are
        /// parsed, so an oversized file is never read far enough to be judged.
        case oversizedAndMalformed
        /// Step 1 beats step 3. A mode-0000 file violates the trust predicate
        /// AND cannot be acquired, and acquisition is asked first — so the
        /// answer is the one that is about the RESOLVER.
        case unacquirableAndUntrusted
        /// ROUND FOUR, FINDING 5, IN ITS EXACT SHAPE. The mode is a perfect
        /// 0600 and the file is oversized, so an implementation that asked
        /// mode-trust, then size, then ACL answers `oversized` — and the
        /// partition says `untrusted`, because a large `st_size` may not win
        /// the answer until every trust check, ACL INSPECTION INCLUDED, has
        /// passed. The mode-0644 arm above cannot catch that ordering; only a
        /// violation living in the ACL can.
        case aclGrantingAndOversized

        var outcome: String {
            switch self {
            case .untrustedAndOversized, .untrustedAndMalformed, .aclGrantingAndOversized:
                CredentialSource.untrusted
            case .oversizedAndMalformed: CredentialSource.oversized
            case .unacquirableAndUntrusted: CredentialSource.unavailable
            }
        }

        var staged: String {
            switch self {
            case .untrustedAndOversized:
                "mode 0644 and \(CredentialSource.ceilingBytes + 1) bytes"
            case .untrustedAndMalformed:
                "mode 0644 and a line that assigns nothing"
            case .oversizedAndMalformed:
                "\(CredentialSource.ceilingBytes + 1) bytes, the last line assigning nothing"
            case .unacquirableAndUntrusted:
                "mode 0000 — unopenable, and a mode the predicate refuses anyway"
            case .aclGrantingAndOversized:
                "a perfect mode 0600 with `group:everyone allow read`, and "
                    + "\(CredentialSource.ceilingBytes + 1) bytes"
            }
        }

        func stage(_ stage: JourneyStage) throws {
            let broken = "a line that is neither comment, blank nor assignment\n"
            switch self {
            case .untrustedAndOversized:
                try stage.plantCredentialBytes(
                    .credentialFile(ofExactly: CredentialSource.ceilingBytes + 1), mode: 0o644)
            case .untrustedAndMalformed:
                try stage.plantCredentialFile("""
                \(CredentialPayload.reference)=\(CredentialPayload.fromFile)
                \(broken)
                """, mode: 0o644)
            case .oversizedAndMalformed:
                var bytes = Data.credentialFile(
                    ofExactly: CredentialSource.ceilingBytes + 1 - broken.utf8.count)
                bytes.append(Data(broken.utf8))
                try stage.plantCredentialBytes(bytes)
            case .unacquirableAndUntrusted:
                try stage.plantCredential(mode: 0o000)
            case .aclGrantingAndOversized:
                try stage.plantCredentialBytes(
                    .credentialFile(ofExactly: CredentialSource.ceilingBytes + 1), mode: 0o600)
                try stage.giveCredentialFileTheACL("group:everyone allow read")
            }
        }
    }

    @Test(arguments: Both.allCases)
    func `the earlier question wins and only one answer is given`(both: Both) throws {
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({ try both.stage(self.stage) },
                                                          in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(answer.reply.isError, "\(answer.reply.text.prefix(400))")
        #expect(outcomesNamed(in: answer.reply.text) == [both.outcome], """
        `.env` was \(both.staged). The ordered partition answers `\(both.outcome)` and cowork \
        stated \(outcomesNamed(in: answer.reply.text)) — a set of names without an order is not \
        a partition, and a reader should never have to ask which of two answers they got: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an oversized file that is otherwise perfect is oversized, not untrusted`() throws {
        // The control the dominance arms need. Without it every one of them
        // would pass on a build that answered `untrusted` for everything.
        #expect(canaryIsAbsent)
        let environment = try stage.credentialStation(port: CredentialSource.unreachablePort)
        stage.removeCredentialFile()

        let answer = try credentialDispatchAfterPlanting({
            try self.stage.plantCredentialBytes(
                .credentialFile(ofExactly: CredentialSource.ceilingBytes + 1), mode: 0o600)
        }, in: environment)

        #expect(answer.planting == nil, "\(String(describing: answer.planting))")
        #expect(outcomesNamed(in: answer.reply.text) == [CredentialSource.oversized], """
        a mode-0600, effective-UID-owned, regular file one byte over the ceiling answered \
        \(outcomesNamed(in: answer.reply.text)). Size is admissibility and not trust: \
        \(answer.reply.text.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end credential.source.trust_dominates_and_the_outcomes_are_ordered
