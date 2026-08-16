import Testing
@testable import CoworkKit

// ─────────────────────────────────────────────────────────────────────────────
//  THE RULE THE LOOP COULD NOT PROVE
// ─────────────────────────────────────────────────────────────────────────────
//
// `monitor` exits when a dispatch is terminal AND its capture has settled, and
// says nothing about the mirror once the ending is in sight. Both halves were
// live in the shipped command and NEITHER was provable through it: the window
// between terminal and settled is about 25 milliseconds wide against a 100ms
// poll, so a test driving the loop observes it approximately never. Measured by
// deleting the suppression outright — the whole journey suite stayed green.
//
// A fixture that forced the window open would have to wedge the settle path for
// a minute inside a 25ms gap, which is racier than the defect it guards; a test
// whose own flakiness is the loudest thing about it trains a reader to ignore
// it. So the judgement moved out of the loop into `MonitorReading.of`, where
// every case is a row and the clock is not a participant. The loop still polls
// at 100ms. Only the decision left it.
//
// What each case is worth, stated once rather than per row:
//
//   NOT TERMINAL        keep watching, and the mirror vocabulary is the whole
//                       point of watching — this is the running dispatch.
//   TERMINAL, PENDING   keep watching, and say NOTHING about the mirror. This
//                       is the row that could not be reached. `settleEvidence`
//                       deletes `live/`, so an account read here is a file on
//                       its way out; a monitor reporting on it raises an alarm
//                       about cowork's plumbing at the moment everything went
//                       right.
//   TERMINAL, SETTLED   leave, with the status a shell branches on.
@Suite struct AMonitorLeavesOnlyWhenTheAnswerIsReadableTests {
    /// Every state a dispatch can hold that is not an ending, and the settlement
    /// values it can hold while there.
    @Test(arguments: [DispatchState.queued, .launching, .running, .awaitingInput],
          [Settlement.pending, .complete, .persistenceUncertain, .persistenceFault])
    func `a dispatch that has not ended is watched, mirror and all`(
        state: DispatchState, settlement: Settlement
    ) {
        // Deliberately paired with a settlement that would end a TERMINAL
        // reading: a build that read settlement first would leave here, on a
        // dispatch still doing the work.
        #expect(MonitorReading.of(state: state, settlement: settlement, verdict: nil)
            == .watch(statingMirrorFacts: true))
    }

    /// THE ROW THE LOOP COULD NOT REACH. Terminal, and the capture has not
    /// settled: still watching, and silent about the mirror.
    @Test(arguments: [DispatchState.succeeded, .failed, .cancelled, .timedOut, .blocked,
                      .needsInput])
    func `an ending whose capture has not settled is still watched, and says nothing about the mirror`(
        state: DispatchState
    ) {
        #expect(MonitorReading.of(state: state, settlement: .pending, verdict: state)
            == .watch(statingMirrorFacts: false), """
            leaving here sends a caller to an answer that is not readable yet, \
            and reporting the mirror here alarms them about a directory the \
            settle path is deleting on purpose
            """)
    }

    /// SETTLED IS `!= pending`, never `== complete`. A record read whose
    /// durability cannot be proved comes back as `persistence_uncertain`, so a
    /// monitor holding out for `complete` holds out for ever.
    @Test(arguments: [Settlement.complete, .persistenceUncertain, .persistenceFault])
    func `every settlement that is not pending is settled enough to leave on`(
        settlement: Settlement
    ) {
        #expect(MonitorReading.of(state: .succeeded, settlement: settlement, verdict: .succeeded)
            == .finish(0))
    }

    /// What a shell sees, for every ending there is. Succeeded is the only zero;
    /// every other ending is an ending that did not succeed, and a caller
    /// branching on `$?` must be able to tell them apart from it.
    @Test(arguments: [DispatchState.failed, .cancelled, .timedOut, .blocked, .needsInput])
    func `an ending that did not succeed leaves with one`(state: DispatchState) {
        #expect(MonitorReading.of(state: state, settlement: .complete, verdict: state)
            == .finish(1))
    }

    /// A terminal, settled record carrying NO verdict at all. Nothing
    /// established that this succeeded, so it may not leave with the code that
    /// says it did — the absence of a verdict is not a quiet yes.
    @Test func `an ending with no verdict recorded is not reported as success`() {
        #expect(MonitorReading.of(state: .succeeded, settlement: .complete, verdict: nil)
            == .finish(1))
    }

    /// The verdict decides the status, not the state beside it. They agree in
    /// every ordinary record — which is exactly why a build reading the wrong
    /// one of the two would look correct everywhere until it mattered.
    @Test func `the recorded verdict decides the status, not the state it sits beside`() {
        #expect(MonitorReading.of(state: .succeeded, settlement: .complete, verdict: .failed)
            == .finish(1))
        #expect(MonitorReading.of(state: .failed, settlement: .complete, verdict: .succeeded)
            == .finish(0))
    }
}
