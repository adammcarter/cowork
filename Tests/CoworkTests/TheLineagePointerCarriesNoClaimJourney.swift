//: @use-case:dispatch.continuation.the_lineage_pointer_carries_no_claim
import Foundation
import Testing

/// The journey for `dispatch.continuation.the_lineage_pointer_carries_no_claim`.
///
/// **Round 2 caught the design contradicting itself two pages apart.** The
/// lineage section called the pointer "the predecessor it continues" and handed
/// that to `list` — while the witness rule above it said continuation is
/// established after the run or not at all. A pointer is written the moment a
/// follow-up is ADMITTED, long before anything is witnessed, so a name
/// containing "continues" lets every later reader infer continuation from a
/// fact that establishes only intent.
///
/// ```
///   attempt-of:    the predecessor this dispatch was BUILT FROM.
///                  written at admission. carries no claim whatever.
///   continuation:  what was ESTABLISHED after the run.
///                  the only field that may ever say `continued`.
/// ```
///
/// **No projection derives continuation from the pointer.** That is a shape
/// decision rather than a rule to remember: the two are different fields, the
/// pointer never carries the word, and a reader that wants to say "continued"
/// has to go and look at the thing that was actually established.
///
/// The suite proves it where it would actually go wrong — a follow-up whose
/// witness FAILED. The pointer is present and correct; nothing anywhere may
/// read it as a continuation.
@Suite
struct TheLineagePointerCarriesNoClaimJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "the pointer carries no claim"
    private var issued: String { "P-ISSUED" }
    private var substituted: String { "P-SOMETHING-ELSE-ENTIRELY" }

    /// A worker that quietly starts over, so the pointer exists and the witness
    /// does not. Every assertion below is about that gap.
    private func unwitnessedChild()
        throws -> (predecessor: String, child: String, status: String,
                   under: [String: String]) {
        let environment = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "pointing", ContinuationWorkers.startingOver(
                    issued, thenIssuing: substituted, saying: followUpPayload(subject)))))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "agent", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), attempt"),
                                  in: environment)
        return (first.id, identifier(next.reply), next.status, environment)
    }

    @Test func `writes the pointer at admission and names it for the attempt it is`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try unwitnessedChild()

        #expect(fact(Continuation.pointer, in: run.status) == run.predecessor,
                """
                the pointer names the dispatch this one was built from, and it is there \
                whether or not anything was witnessed: \(run.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps the word continued out of the pointer entirely`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try unwitnessedChild()

        #expect(fact(Continuation.verdict, in: run.status) == Continuation.unwitnessed,
                "the witness failed, which is the case the pointer must not paper over: \(run.status)")
        #expect(!coworkStates("continues", in: run.status)
                    && !coworkStates("continued-from", in: run.status)
                    && !coworkStates("continuation-of", in: run.status),
                """
                round 2's finding: a pointer named for continuation lets a reader infer one \
                from a fact established at admission. The pointer and the verdict are \
                different fields and the pointer never carries the word: \(run.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `never renders continuation on a list row from the pointer alone`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try unwitnessedChild()

        let page = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_list", ["scope": "global", "id": run.child]) },
        ], environment: run.under)[2]?.text ?? ""

        #expect(fact(Continuation.pointer, in: run.status) == run.predecessor,
                "the follow-up exists and carries its pointer: \(run.status)")
        #expect(page.contains("id: \(run.child)"),
                "the row is there, or the assertion below is about an empty page: \(page)")
        #expect(!page.contains(Continuation.continued),
                """
                no projection derives continuation from the pointer. `list` is exactly where \
                the shortcut is tempting — one bounded row, no room for the verdict — and \
                exactly where it would be believed: \(page)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `renders the same verdict from status whether or not the pointer is read`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let run = try unwitnessedChild()

        // The whole rendering, cowork's own lines only. The word may appear
        // once and only under the verdict key — an `attempt-of` line that
        // carried it, or a summary line that repeated it, would put a claim in
        // front of a reader who never looked at what was established.
        #expect(fact(Continuation.verdict, in: run.status) == Continuation.unwitnessed,
                """
                the verdict is stated, and it is the honest one — nothing was established \
                here: \(run.status)
                """)
        #expect(!coworkStates(Continuation.continued, in: run.status),
                """
                and `continued` is not a KEY anywhere either — the verdict is one field with \
                three values, never a flag that can be present and false: \(run.status)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.the_lineage_pointer_carries_no_claim
