//: @use-case:session.a_transfer_cowork_cannot_account_for_says_so
import Foundation
import Testing

/// The journey for `session.a_transfer_cowork_cannot_account_for_says_so`.
///
/// `uncertain` is a real member of the settlement vocabulary and it was the
/// hardest thing in the slice to produce on purpose. A crash after the pipe
/// write but before durable settlement leaves cowork unable to say whether the
/// worker received anything — and the whole product exists not to fill that in
/// with success. Same discipline as `persistence_uncertain`.
///
/// **The crash is already in the harness.** `converse` terminates cowork with a
/// signal after its last step, and cowork installs no handler — its drain runs
/// only after `waitUntilCompleted()` returns, which a signal never lets happen.
/// So `converse` IS the abrupt death, and pairing it with a write that is
/// provably still in the kernel makes the window deterministic rather than
/// lucky:
///
/// ```
///   worker declares turn 1, then stops reading and holds its input open
///   reply carries more than a 64 KiB pipe can take  →  write BLOCKS
///   converse ends                                   →  SIGTERM, no drain
///   a second cowork reads the record                →  it must say `uncertain`
/// ```
///
/// The failure it catches is the tempting one: settle to `complete` when the
/// write returns, or to `fault` when nobody is left to ask. The first vouches
/// for a delivery nobody observed; the second throws away a delivery that may
/// well have happened. Only `uncertain` is true.
@Suite
struct AnInterruptedTransferIsNeverCalledCompleteJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Kill a cowork mid-transfer, then ask a fresh one what happened.
    private func afterTheOwnerDiedMidTransfer() throws -> String {
        let pids = stage.path("interrupted-pids")
        let environment = try stage.configured(stage.interactiveBackend(
            "interrupted",
            running: try stage.script("interrupted", stubbornSessionWorker(recording: pids))))
        let message = sessionPayload(String(repeating: "unfinished ", count: 20_000))

        // `converse`, deliberately, and never `drain`: the point is the ending
        // cowork never got to write.
        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": sessionPayload("turn one"), "backend": "interrupted",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_reply",
                               ["id": dispatched(replies, at: 2), "expected_turn_id": 1,
                                "message": message]) },
        ], environment: environment)

        // The worker outlived the cowork that was signalled, which is the
        // condition under test — and nothing may leave it behind.
        let orphans = processesRecorded(in: pids)
        defer { stopSurvivors(orphans) }

        let id = dispatched(held, at: 2)
        #expect(fact("reply-admission", in: try #require(held[4]).text) == "committed",
                "there was an admitted transfer to be uncertain about")

        let after = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: environment)
        return try #require(after[2]).text
    }

    @Test func `a transfer interrupted mid-write is recorded uncertain`() throws {
        let recovered = try afterTheOwnerDiedMidTransfer()

        #expect(fact("input-transfer", in: recovered) == "uncertain",
                "cowork cannot infer receipt, and it says exactly that. \(recovered)")
    }

    @Test func `an interrupted transfer is never called complete`() throws {
        // The two lies this state exists to refuse, named separately because a
        // build will be tempted by one or the other and they fail differently.
        let recovered = try afterTheOwnerDiedMidTransfer()

        #expect(fact("input-transfer", in: recovered) != "complete",
                "`complete` means cowork finished the reviewed frame write, which it did not")
        #expect(fact("input-transfer", in: recovered) != "pending",
                "and nothing is still coming: the process that would have settled it is gone")
    }

    @Test func `the turn identity survives so late evidence can be correlated`() throws {
        // Durable turn identity is recovery evidence, not an offer to restore
        // the conversation — the worker cannot be resumed and this never claims
        // otherwise.
        let recovered = try afterTheOwnerDiedMidTransfer()

        #expect(fact("current-turn", in: recovered) == "2",
                "the admitted turn is still identifiable after the crash. \(recovered)")
        #expect(fact("last-successful-turn", in: recovered) == "1",
                "and the turn that really did succeed is still true. \(recovered)")
    }

    @Test func `the record still reaches an ending with a cause`() throws {
        // The owner is gone, so the sweep takes responsibility — and the ending
        // it commits carries its own cause rather than borrowing the transfer's.
        // A record left `running` with its owner gone is work no later reader
        // can account for.
        let recovered = try afterTheOwnerDiedMidTransfer()

        #expect(fact("state", in: recovered) == "cancelled", "\(recovered)")
        #expect(fact("cancellation-cause", in: recovered) == "owner_loss",
                "the station's loss, not an input-delivery fault. \(recovered)")
        #expect(!recovered.contains("unfinished unfinished"),
                "and recovery evidence never echoes the reply body. \(recovered)")
    }
}
//: @use-case:end session.a_transfer_cowork_cannot_account_for_says_so
