@testable import CoworkKit
import Testing

/// The state the whole live-session slice is named after.
///
/// ADR 018 clause 1 defines `awaiting_input` as a live interactive dispatch
/// between completed turns, and clause 1 is explicit that it is NOT terminal.
/// The distinction it carries is the feature: **`awaiting_input` is a worker
/// still running; `needs_input` is a worker that has gone.** A build that
/// folded them together, or that added the case as a sixth ending, would read
/// identically on the wire and mean the opposite thing.
///
/// Every assertion goes through `rawValue` rather than a case name on purpose.
/// The case does not exist yet, and naming it would break the whole test target
/// rather than this one behaviour — a red that says "the vocabulary does not
/// hold this word" is worth more than a red that says "nothing compiles".
@Suite
struct AwaitingInputIsALiveStateTests {

    /// The persisted spelling, which is also what `list`, `status` and the
    /// filter vocabulary all compare against.
    private var awaiting: DispatchState? { DispatchState(rawValue: "awaiting_input") }

    @Test func `the lifecycle vocabulary holds awaiting_input`() {
        #expect(awaiting != nil, """
        ADR 018 clause 1 names it. A state nothing can decode is a state no \
        record can carry and no filter can ask for.
        """)
        #expect(DispatchState.allCases.contains { $0.rawValue == "awaiting_input" }, """
        allCases is what the closed filter vocabulary and every exhaustive \
        switch are built from.
        """)
    }

    @Test func `an awaiting worker is live and a needs_input worker is gone`() {
        #expect(awaiting?.isTerminal == false,
                "terminal would commit an ending for a worker still holding the pipe")
        #expect(DispatchState.needsInput.isTerminal,
                "the contrast that names the feature: needs_input stays an ending")
        #expect(DispatchState.blocked.isTerminal,
                "and blocked never becomes an alias for a live session")
    }

    @Test func `an awaiting session can still reach every ending an ending can be`() {
        // A live worker holding an open pipe can be finished, can fail, can be
        // cancelled, and can run out of time. Reaching none of them would make
        // the state a trap: a record nothing could ever settle.
        #expect(awaiting?.canEnd(as: .succeeded) == true, "finish commits the last good turn")
        #expect(awaiting?.canEnd(as: .failed) == true)
        #expect(awaiting?.canEnd(as: .cancelled) == true)
        #expect(awaiting?.canEnd(as: .timedOut) == true, "the input-wait bound expires here")
    }

    @Test func `awaiting_input is somewhere a dispatch goes, never somewhere it ends`() {
        // `canEnd` answers "may this be the ENDING", and the answer must be no.
        // A build that let a running dispatch be settled AS awaiting_input would
        // have written a terminal record for a worker that is still there.
        #expect(awaiting.map { DispatchState.running.canEnd(as: $0) } == false)
        #expect(awaiting.map { DispatchState.queued.canEnd(as: $0) } == false)
    }
}
