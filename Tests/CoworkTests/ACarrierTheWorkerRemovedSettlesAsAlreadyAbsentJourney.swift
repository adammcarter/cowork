//: @use-case:dispatch.standing.a_carrier_the_worker_removed_settles_as_already_absent
import Foundation
import Testing

/// The journey for
/// `dispatch.standing.a_carrier_the_worker_removed_settles_as_already_absent`.
///
/// The design fixes THREE cleanup words, and a vocabulary is only worth having
/// if each word can actually be reached:
///
/// ```
///   standing.cleanup=removed          cowork unlinked the file it created
///   standing.cleanup=already_absent   there was nothing left to unlink
///   standing.cleanup=failed           it tried, and the filesystem said no
/// ```
///
/// `failed` is staged next door, by a carrier made immutable. `already_absent`
/// had nowhere to be reached from at all: every other arm in this slice either
/// leaves the carrier alone or replaces it, and a build that never emitted the
/// word would have passed the whole suite. A word no test can reach is a word
/// the implementation is free to leave unimplemented, and a caller branching on
/// it would wait for ever.
///
/// The staging used to be the smallest thing a worker can do — `rm -f` its own
/// carrier — and it is no longer possible: cowork takes the write bit off the
/// carrier's own directory, so an ordinary worker's `rm` answers `Permission
/// denied` and the file survives. That is the point of the seal, and it means
/// this word is now reachable only through a worker that unseals the directory
/// first.
///
/// The word still has to exist and still has to be honest. Reconciliation of a
/// carrier a dead dispatch left behind reaches it without any worker at all,
/// and a caller branching on it would wait for ever if settlement guessed
/// `removed` instead.
@Suite
struct ACarrierTheWorkerRemovedSettlesAsAlreadyAbsentJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// One row whose worker deletes its carrier and puts NOTHING in its place,
    /// and one whose worker leaves it exactly where cowork put it.
    ///
    /// Nothing in its place is the whole difference from the identity journey
    /// next door: there the pathname goes on naming something, and the question
    /// is whose file it is. Here the pathname names nothing at all, and the
    /// question is which word settlement uses.
    private func configured() throws -> [String: String] {
        let tidy = try stage.standingWorker("tidy", alsoDoing: """
        if [ -n "$carrier" ]; then
          chmod u+w "$(dirname "$carrier")"
          rm -f "$carrier"
        fi
        """)
        let ordinary = try stage.standingWorker("ordinary")
        return try stage.configured(stage.standingBackend("tidies", running: tidy)
            + stage.standingBackend("leaves", running: ordinary))
    }

    @Test func `records already_absent when the worker removed the carrier itself`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "tidies", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("tidy")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(witness.prose == Data(conspicuousProse.utf8), """
            the worker never read a carrier, so it had nothing to delete and nothing here is \
            being observed: \(witness.summary)
            """)
        #expect(!FileManager.default.fileExists(atPath: witness.carrier), """
            the worker's own `rm` did not take: `\(witness.carrier)` is still there, so the \
            state this test settles was never staged
            """)

        #expect(outcome.status.contains("standing.cleanup=already_absent"), """
            the carrier was gone before settlement and the record does not say so. This is the \
            third word the design fixes and the only one nothing else in this slice can reach: \
            \(outcome.status)
            """)
        #expect(!outcome.status.contains("standing.cleanup=removed"), """
            cowork claims it removed a carrier that was not there to remove: \(outcome.status)
            """)
        #expect(!outcome.status.contains("standing.cleanup=failed"), """
            and nothing failed either — an absent file is not an error, and calling it one \
            would put a false red in a record a caller branches on: \(outcome.status)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `keeps removed and already_absent as two different observations`() throws {
        // The arm that stops the one above being satisfied by a build that
        // answers `already_absent` for everything. Same station, same prose, one
        // difference: this worker leaves the carrier where cowork put it, so
        // cowork really does remove it and must say the other word.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)

        let outcome = try standingDispatch("work", to: "leaves", prose: conspicuousProse,
                                           in: try configured())

        let witness = stage.witness("ordinary")
        #expect(!outcome.wasRefused, "\(outcome.refusal)")
        #expect(witness.ran, "no worker ran: \(witness.summary)")
        #expect(outcome.status.contains("standing.cleanup=removed"), """
            an untouched carrier was removed by cowork itself, and the record uses some other \
            word for it — two different observations must not collapse into one: \
            \(outcome.status)
            """)
        #expect(!outcome.status.contains("standing.cleanup=already_absent"), """
            settlement calls its own removal `already_absent`, which is the word for a file \
            that was gone before it looked: \(outcome.status)
            """)

        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }
}
//: @use-case:end dispatch.standing.a_carrier_the_worker_removed_settles_as_already_absent
