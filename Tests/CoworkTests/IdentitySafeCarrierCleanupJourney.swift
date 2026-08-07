//: @use-case:dispatch.standing.cleanup_unlinks_the_file_cowork_created_and_never_what_replaced_it
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.cleanup_unlinks_the_file_cowork_created_and_never_what_replaced_it`.
///
/// **Round 5 named this as the place an otherwise faithful implementation fails
/// first**, and it is the first red test of the slice for that reason. The spec
/// says cowork unlinks the file IDENTITY it created, never whatever now sits at
/// the name — because a worker may have replaced it, and the pathname is inside
/// a directory the worker was handed the location of.
///
/// ```
///   1  cowork creates the carrier and retains its identity
///   2  the worker replaces THAT PATHNAME with a different file
///   3  the dispatch settles
///   4  the stranger's file is still there, byte for byte
///   5  and cowork does not claim it removed a carrier
/// ```
///
/// A build that lstats the pathname, compares an inode and then unlinks the
/// PATH still passes steps 1 to 3 and fails 4. A build that unlinks blindly
/// deletes a file it never made — which, once the carrier lives under a records
/// root a worker can be told the path of, is a deletion primitive pointed at
/// whatever the worker chooses to put there.
///
/// **The stronger TOCTOU variant is not staged here, and deliberately not
/// approximated.** Injecting the replacement BETWEEN the identity check and the
/// unlink needs a point inside cowork's own process; from outside it can only
/// be raced, and a race that lands sometimes is a test that reports the
/// implementation's timing rather than its correctness. What closes that hole is
/// the implementation unlinking by an identity it HOLDS — an open descriptor —
/// rather than by a name it re-resolves, and no black-box journey can observe
/// the difference. It is named in the row instead, where it cannot be lost.
@Suite
struct IdentitySafeCarrierCleanupJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The bytes the worker puts where the carrier stood. Nothing cowork wrote
    /// looks remotely like this, so a file holding them is unambiguously not
    /// cowork's.
    private let strangerBytes = "A STRANGER FILE - never coworks carrier\n"

    /// A worker that deletes the carrier and writes its own file at the same
    /// pathname, so the NAME survives and the IDENTITY does not.
    ///
    /// `rm` then `printf`, rather than a plain overwrite: an overwrite keeps the
    /// inode, and a cleanup matching on identity would then be right to remove
    /// it. The whole subject here is a pathname that now names something else.
    ///
    /// **The `chmod u+w` is the subject, not plumbing.** Cowork takes the write
    /// bit off the carrier's own directory, so an ordinary worker cannot reach
    /// this hazard at all — `rm` answers `Permission denied` and no swap
    /// happens. Reaching it now takes a worker that deliberately unseals the
    /// directory, which is the same-uid sabotage ADR 002 clause 10 puts outside
    /// v1's threat model. What is under test is the SECOND lock: even for that
    /// worker, cowork removes the file it created and never the one left in its
    /// place.
    private func configured() throws -> [String: String] {
        let worker = try stage.standingWorker("replacer", alsoDoing: """
        if [ -n "$carrier" ]; then
          chmod u+w "$(dirname "$carrier")"
          rm -f "$carrier"
          printf '\(strangerBytes)' > "$carrier"
        fi
        """)
        return try stage.configured(stage.standingBackend("rules", running: worker))
    }

    @Test func `leaves a stranger's file alone where its own carrier stood`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("replacer")
        #expect(!outcome.wasRefused, "nothing was staged, so this proved nothing: \(outcome.refusal)")
        #expect(witness.ran, "no worker ran, so nothing ever replaced anything: \(witness.summary)")
        #expect(!witness.carrier.isEmpty, """
            the worker was never told where the carrier was, so it could not replace it: \
            \(witness.summary)
            """)

        // THE CLAIM. The pathname now names the worker's file, and cowork's
        // cleanup must have nothing to do with it.
        let left = FileManager.default.contents(atPath: witness.carrier)
        #expect(left == Data(strangerBytes.utf8), """
            the file standing at `\(witness.carrier)` after settlement is not the one the \
            worker put there — cowork unlinked a NAME rather than the identity it created. \
            Found: \(left.map { String(decoding: $0, as: UTF8.self) } ?? "nothing at all")
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `never claims it removed a carrier it did not remove`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: try configured())

        // Cleanup is an OBSERVED OUTCOME, never an assumption: round 1 finding 4
        // put `removed`, `already_absent` and `failed` in the vocabulary
        // precisely so a settlement cannot report a removal it did not perform.
        //
        // THE EXACT WORD, rather than merely "not removed". The worker deleted
        // the file cowork created, so the honest observation is that the carrier
        // was already gone. Accepting anything that is not `removed` accepts
        // `failed` as well — and `failed` here is a second false claim in the
        // other direction, saying an attempt went wrong when nothing did. A
        // vocabulary a caller can branch on is one where each word means one
        // thing.
        #expect(outcome.status.contains("standing.cleanup"), """
            settlement recorded no cleanup outcome at all, so a removal that failed and one \
            that happened are the same silence: \(outcome.status)
            """)
        #expect(outcome.status.contains("standing.cleanup=already_absent"), """
            the carrier cowork created was gone before settlement, so the outcome it observed \
            is `already_absent` — not `removed`, which it did not do, and not `failed`, which \
            claims an attempt went wrong when nothing did: \(outcome.status)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `removes the carrier it did create, and says that it did`() throws {
        // The other side of the same rule, and the one that stops the test above
        // being satisfied by a build that never cleans up anything. An ordinary
        // worker leaves the carrier where cowork put it, so the identity still
        // matches at settlement and the removal is real.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let worker = try stage.standingWorker("ordinary")
        let environment = try stage.configured(stage.standingBackend("rules", running: worker))
        let outcome = try standingDispatch("work", to: "rules", prose: conspicuousProse,
                                           in: environment)

        let witness = stage.witness("ordinary")
        #expect(witness.ran, "no worker ran: \(outcome.refusal)")
        #expect(outcome.status.contains("standing.cleanup=removed"), """
            the carrier was cowork's own and untouched at settlement, so the removal is a fact \
            it observed: \(outcome.status)
            """)
        #expect(!FileManager.default.fileExists(atPath: witness.carrier), """
            the prose is still on disk at `\(witness.carrier)` after the dispatch settled
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.cleanup_unlinks_the_file_cowork_created_and_never_what_replaced_it
