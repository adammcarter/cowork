//: @use-case:dispatch.continuation.a_failed_resume_returns_nothing_cowork_can_read_as_success
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.a_failed_resume_returns_nothing_cowork_can_read_as_success`.
///
/// **The measurement round 2 demanded, pinned as behaviour.** The review asked
/// for the converse of the witness — *same handle → resumed* — and the spike
/// answered it with something stronger than a comparison, in the PRODUCTION
/// command shape and not a convenient one:
///
/// ```
///   --output-format json  +  a dead handle
///        → exit 1
///        → ZERO bytes of stdout
///        → "No conversation found with session ID" on stderr
/// ```
///
/// A non-resume returns no completion object at all, so there is nothing that
/// could carry a handle back. That is what this suite pins, and it pins it as
/// three separate refusals to over-read:
///
/// ```
///   the exit status       is NOT read as an ending that succeeded
///   the empty stdout      is NOT read as "the handle came back and matched"
///   the dead chain        issues NO handle of its own, so nothing continues
///                         past it wearing the predecessor's lineage
/// ```
///
/// It matters that the first spike measured the WRONG shape and read exit 0.
/// A measurement taken in a shape the product will not use is not a measurement
/// of the product — so the fixture here reproduces the shape that ships.
@Suite
struct AFailedResumeReturnsNothingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a dead handle answers with nothing"
    private var handle: String { "H-ABOUT-TO-DIE" }

    /// One world: a backend whose resume path is the measured dead-handle
    /// shape. Its fresh path is ordinary, so the predecessor is a perfectly
    /// normal dispatch that left a perfectly normal handle behind.
    private func world() throws -> [String: String] {
        let image = try stage.continuationExecutable(
            "deadhandle",
            ContinuationWorkers.refusingTheHandle(handle, saying: followUpPayload(subject)))
        return try stage.configured(stage.continuingBackend("gone", running: image))
    }

    private func predecessorThenFollowUp() throws -> (predecessor: String, followUp: String,
                                                      reply: [String: Any]) {
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "gone", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), continue"),
                                  in: environment)
        return (first.status, next.status, next.reply)
    }

    @Test func `never reads a resume that produced no output as a continuation`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenFollowUp()

        #expect(fact(Continuation.issued, in: run.predecessor) == Continuation.present,
                """
                the predecessor left a real handle behind, or there is nothing to kill here. \
                Presence rather than the bytes: a handle is a capability, and ADR 003 clause 8 \
                says `status` never returns one: \(run.predecessor)
                """)
        #expect(spokenOnStdout(run.predecessor).contains(handle),
                """
                and it is THIS fixture's handle — read off the worker's own completion object, \
                which is the worker's to publish. Without it, `present` alone would be satisfied \
                by a build that recorded some other handle entirely: \(run.predecessor)
                """)
        #expect(fact(Continuation.verdict, in: run.followUp) == Continuation.unwitnessed,
                """
                a failed resume returns no completion object, so there is nothing that could \
                carry the handle back — and absent evidence is never filled in with success: \
                \(run.followUp)
                """)
        #expect(fact(Continuation.verdict, in: run.followUp) != Continuation.continued,
                "silence is not a witness: \(run.followUp)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `records that no handle came back rather than leaving the question open`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenFollowUp()

        #expect(fact(Continuation.sent, in: run.followUp) == Continuation.present,
                """
                the record says a handle WAS sent, so a reader can see that something was tried \
                rather than only that it did not work: \(run.followUp)
                """)
        // WHICH handle, read off the worker's own refusal rather than off
        // cowork's field. This fixture prints the handle it was resumed with,
        // so its stderr naming `handle` proves cowork sent exactly those bytes —
        // the claim the old `== handle` assertion made, at the layer where a
        // handle is legitimately allowed to be, and disclosing nothing cowork
        // chose to disclose.
        #expect(run.followUp.contains("No conversation found with session ID: \(handle)"),
                """
                the predecessor's own handle was not the thing cowork sent. Presence says a \
                handle went out; the worker saying which one back is what makes that checkable \
                without `status` handing anybody a capability: \(run.followUp)
                """)
        #expect(fact(Continuation.returned, in: run.followUp) == Continuation.absent,
                """
                "a handle came back" and "no handle came back at all" are different facts and a \
                caller acts differently on them — and WHICH handle came back is answered by the \
                verdict beside this line, never by bytes: \(run.followUp)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps the workers own ending out of the continuation verdict`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenFollowUp()

        #expect(fact("state", in: run.followUp) == "failed",
                """
                exit 1 is an ordinary failed dispatch. The continuation verdict explains \
                nothing about the ending and the ending decides nothing about the \
                continuation: \(run.followUp)
                """)
        #expect(run.followUp.contains("No conversation found with session ID"),
                """
                the worker's own reason survives on stderr, where the caller can read it — \
                cowork does not swallow the one line that says why: \(run.followUp)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `issues no handle of its own from a resume that never happened`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try predecessorThenFollowUp()

        #expect(!coworkStates(Continuation.issued, in: run.followUp),
                """
                a dispatch that produced no completion object issued nothing, so no third \
                dispatch can be built on it — a chain must not continue past a resume that \
                demonstrably did not happen: \(run.followUp)
                """)
        #expect(!run.reply.isError,
                """
                and none of this is a REFUSAL: the follow-up was admitted, launched and \
                ended honestly. Refusing here would deny a dispatch that really ran: \
                \(run.reply.text)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_failed_resume_returns_nothing_cowork_can_read_as_success
