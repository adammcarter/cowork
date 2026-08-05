@testable import CoworkKit
import Testing

/// The collision the live-session design names by line: `list`'s state filter
/// is a CLOSED vocabulary, and a spelling outside it is refused rather than
/// answered with an empty page. So a new lifecycle state is not optional work
/// for the filter — until it is in the vocabulary, the one question a caller
/// most wants to ask ("which sessions are waiting for me?") is a refusal.
///
/// It is also the sharp edge of the mistake: a build that added the state to
/// the record but not to `DispatchState.allCases` would persist and render
/// `awaiting_input` perfectly while refusing every attempt to filter for it.
@Suite
struct AwaitingInputPassesTheClosedFilterTests {

    @Test func `a caller can narrow a listing to the sessions waiting for them`() throws {
        let filter = try ListFilter(state: "awaiting_input")

        #expect(filter.state == "awaiting_input", "kept as the exact persisted spelling")
        #expect(filter.narrows, "a state predicate restricts, so the filtered walk runs")
    }

    @Test func `a state outside the vocabulary still names the whole vocabulary back`() {
        // The refusal enumerates `DispatchState.allCases`, so it is also the
        // surface on which a missing state is visible to a caller who mistyped.
        // A build that knows about awaiting_input everywhere except here offers
        // a list of options that does not contain the option.
        let refusal = ListFilter.Refusal.stateOutsideVocabulary("awating_input")

        #expect(refusal.message.contains("awaiting_input"),
                "the closed vocabulary a caller is offered must include the live state")
        #expect(refusal.message.contains("needs_input"),
                "and must still include the ending it is told apart from")
    }

    @Test func `the two words stay separate questions`() throws {
        // One is a worker still running, the other a worker that has gone. A
        // filter that answered both with the same rows would erase the whole
        // distinction at exactly the surface an orchestrator uses to find work
        // that needs it.
        let live = try ListFilter(state: "awaiting_input")
        let gone = try ListFilter(state: "needs_input")

        #expect(live != gone)
        #expect(live.state != gone.state)
    }
}
