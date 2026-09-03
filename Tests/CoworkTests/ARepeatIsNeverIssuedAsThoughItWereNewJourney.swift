//: @use-case:dispatch.next_call.a_repeat_is_never_issued_as_though_it_were_new
import Foundation
import Testing

/// The journey for `dispatch.next_call.a_repeat_is_never_issued_as_though_it_were_new`.
///
/// **The Critical finding, and the repro nobody had written.** Round one,
/// finding 1:
///
/// ```
///   wait → timeout → state: running → next: wait → timeout → …
/// ```
///
/// A mandatory directive derived purely from state regenerates itself for ever
/// against a worker that never ends. v1 said "never a loop" on one page and
/// built one on the next; v2 changed the accompanying SENTENCE and round two
/// correctly refused that as dodging rather than fixing — the graph is identical
/// whatever words come with it.
///
/// **What actually fixes it is the condition, and it is not a thing a test can
/// see.** The directive is authoritative only if the caller chooses to go on
/// observing this dispatch; cowork does not decide when to give up, because it
/// has no basis to. That is prose about modality, and this suite says so rather
/// than pretending to pin it — see the report's gap list.
///
/// What IS observable is the other half, and it stands on its own: when a `wait`
/// reaches its ceiling cowork has ESTABLISHED something it did not know before —
/// that this worker was still running after the whole limit elapsed — and
/// emitting a byte-identical reply would be cowork failing to use a fact it had
/// just acquired. Same call, different reply.
@Suite
struct ARepeatIsNeverIssuedAsThoughItWereNewJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `two consecutive wait timeouts name the same call and are not the same reply`()
        throws
    {
        #expect(canaryIsAbsent)
        // The worker says NOTHING on either channel and simply stays up. That is
        // load-bearing: the two replies then differ only where cowork has
        // learned something, so byte-inequality below cannot be satisfied by a
        // line of transcript arriving between the calls.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "silent", running: try stage.script("silent",
                                                loiteringWorker(recording: pids, seconds: 30))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("I will outlast two waits"),
                          "backend": "silent", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 1]) },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 1]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 1]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let id = minted(replies, at: 2)
        let answers = try [3, 4, 5].map { try #require(replies[$0]) }
        let first = answers[0].text
        let second = answers[1].text
        let third = answers[2].text

        // The staging: all three really did reach their ceiling against a worker
        // that is still there. Without this the suite proves nothing about
        // repeats at all.
        for (n, reply) in [(1, first), (2, second), (3, third)] {
            #expect(NextCall.liveStates.contains(fact("state", in: reply) ?? ""),
                    "wait \(n) timed out on a dispatch that is still live. \(reply)")
        }

        #expect(directive(in: first) == NextCall.waiting(on: id)
                && directive(in: second) == NextCall.waiting(on: id), """
        The SAME call, both times. Cowork does not decide when a caller should \
        give up and has no basis to, so it does not withdraw the only call that \
        advances this. \(second)
        """)

        // WHAT differs, pinned. The design says only "a different sentence" and
        // never says what — and at equal timeouts its own example is
        // byte-identical, so the obligation it states could not be met by the
        // wire it drew. GREEN closed that with a count, and this is where the
        // choice is recorded rather than left for the next reader to rediscover:
        // the limit alone tells a timed-out wait from a first reply, and only a
        // counter tells the second timeout from the third.
        let mintReply = replies[2]?.text ?? ""
        #expect(fact(NextCall.expiredAfter, in: second) == "1s",
                "the limit that actually elapsed, in cowork's own words. \(second)")
        #expect(fact(NextCall.waitsExpired, in: first) == "1"
                && fact(NextCall.waitsExpired, in: second) == "2"
                && fact(NextCall.waitsExpired, in: third) == "3", """
        and the count MOVES. Three equal-limit waits is the case the design's own \
        example could not distinguish: without a counter the second and third \
        replies are byte-identical, and "never a repeat presented as new" fails \
        on its own terms.\n\nFIRST:\n\(first)\n\nSECOND:\n\(second)\n\nTHIRD:\n\(third)
        """)
        #expect(!states(NextCall.expiredAfter, in: mintReply)
                && !states(NextCall.waitsExpired, in: mintReply), """
        And a reply about a dispatch nobody has waited on carries none of it. A \
        count present before anything expired would be cowork reporting an \
        observation it never made. \(mintReply)
        """)

        #expect(second != first, """
        And not the same REPLY. The second time, "this worker is still running" \
        is a fact cowork established by waiting the whole limit out, where the \
        first time it was a hope. Handing back byte-identical text is cowork \
        failing to use something it just learned — and it is what makes an \
        indefinitely repeatable call read as though nothing were happening. \
        \n\nFIRST:\n\(first)\n\nSECOND:\n\(second)
        """)
        #expect(third != second, """
        Three times, still not repeating itself. Two calls could be told apart by \
        a one-off; three is a pattern. \(third)
        """)
        #expect(answers.allSatisfy { !$0.isError }, """
        And a caller that keeps going is answered rather than refused. Cowork \
        does not escalate a repeat into an error, because a caller still \
        observing a live dispatch has done nothing wrong.
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.a_repeat_is_never_issued_as_though_it_were_new
