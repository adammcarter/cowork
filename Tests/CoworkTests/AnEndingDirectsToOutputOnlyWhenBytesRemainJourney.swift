//: @use-case:dispatch.next_call.an_ending_directs_to_output_only_when_bytes_remain
import Foundation
import Testing

/// The journey for `dispatch.next_call.an_ending_directs_to_output_only_when_bytes_remain`.
///
/// **RED's first pass pinned the opposite of this, and was wrong.** v1 said an
/// ended dispatch says nothing, because `wait` embeds the transcript inline and
/// the caller "already holds the output". Round one doubted it; the design
/// measured it on a worker printing 4,000 lines:
///
/// ```
///   wait's inline stdout    2,227 characters, beginning MID-LINE, no marker
///   output, same dispatch  87,804 characters
/// ```
///
/// Cowork silently truncates to a tail and does not say it did. So after an
/// ending there IS something to do — and terminal is not the same as finished.
/// `isTerminal` establishes that the worker is gone; it establishes nothing
/// about whether the work's bytes are all in the caller's hands.
///
/// **The directive is derived from the FACT, never from the state**, and that
/// distinction is the whole row rather than a nicety. Today every non-trivial
/// ending is partial because of the truncation defect, so a build keyed on
/// `isTerminal` passes the first test below and fails the second. The second is
/// what makes this a derivation and not a lookup — and it is what stops cowork
/// emitting a call nobody needs on the day the truncation defect is fixed.
@Suite
struct AnEndingDirectsToOutputOnlyWhenBytesRemainJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The three endings a worker can reach while having said far more than
    /// cowork retains inline. Parameterised because the claim is identical and
    /// only the ending differs — and because three arms is what proves the
    /// directive follows the OUTPUT fact rather than the word `succeeded`.
    enum Ending: String, CaseIterable, Sendable {
        case succeeded
        case failed
        case timedOut = "timed_out"

        /// Say a great deal, then reach this ending.
        func worker(saying what: String) -> String {
            let flood = NextCallWorkers.saying(lines: 4_000, marked: what)
            switch self {
            case .succeeded: return flood
            case .failed: return flood.replacingOccurrences(of: "exit 0", with: "exit 3")
            case .timedOut: return flood.replacingOccurrences(of: "exit 0",
                                                              with: "sleep 600")
            }
        }

        /// Generous, and deliberately so. Four thousand `printf`s in a shell
        /// loop are not instant, and a ceiling tight enough to be quick would
        /// cut the flood short — measuring the machine rather than the rule.
        var ceilingSeconds: Int? { self == .timedOut ? 10 : nil }
    }

    @Test(arguments: Ending.allCases)
    func `an ending whose transcript was truncated says output advances it`(_ ending: Ending)
        throws
    {
        #expect(canaryIsAbsent)
        let name = "flood-\(ending.rawValue)"
        let script = try stage.script(name, ending.worker(saying: nextCallPayload("flood")))
        let row = ending.ceilingSeconds.map {
            stage.backend(name, running: script, ceilingSeconds: $0)
        } ?? stage.backend(name, running: script)
        let environment = try stage.configured(row)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("say more than fits"), "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 60]) },
            { replies in .call(id: 4, "dispatch_output",
                               ["id": minted(replies, at: 2), "source": "stdout"]) },
        ], environment: environment)

        let id = minted(replies, at: 2)
        let settled = try #require(replies[3]).text
        let page = try #require(replies[4]).text

        #expect(fact("state", in: settled) == ending.rawValue,
                "the staging holds: this really is the ending under test. \(settled)")

        // The established fact the directive is derived from, read off the reply
        // rather than assumed — a journey that guessed at a size would prove the
        // truncation is somewhere, not that cowork knows it happened.
        #expect(states(NextCall.droppedBytes, in: settled), """
        cowork ESTABLISHED that bytes were lost. Without this line the directive \
        below would be derived from nothing, which is the thing this repository \
        refuses. \(settled)
        """)
        #expect(directive(in: settled) == NextCall.fetching(id), """
        The worker is gone and the caller is NOT holding what it said. An ending \
        that says nothing here leaves a caller believing a truncated tail is the \
        whole answer — and it begins mid-line, with no marker saying so. \(settled)
        """)

        // And the proof that the directive is worth making. Without this the
        // first assertion is a claim about a line rather than about the world.
        #expect(spokenOnStdout(settled).count < page.count, """
        `output` really does return more than `wait` embedded — \
        \(spokenOnStdout(settled).count) characters inline against \(page.count) \
        from the page. If these were equal the directive would be sending a \
        caller for something they already had.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an ending whose whole transcript is shown says nothing advances it`() throws {
        #expect(canaryIsAbsent)
        // The arm that makes the first one a derivation. A build keyed on
        // `isTerminal` — or one that simply always emits `output` after an
        // ending — passes every arm above and fails here.
        let pids = stage.path("pids")
        let environment = try stage.configured(
            stage.backend("brisk", running: try stage.script("brisk", NextCallWorkers.finishing(
                saying: nextCallPayload("a short and complete answer"))))
            + stage.backend("loiterer",
                            running: try stage.script("loiterer",
                                                      loiteringWorker(recording: pids,
                                                                      seconds: 30))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("say something short"), "backend": "brisk",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("still going"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_output",
                               ["id": minted(replies, at: 2), "source": "stdout"]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let settled = try #require(replies[3]).text
        let alive = try #require(replies[4]).text
        let page = try #require(replies[5]).text

        #expect(directs(alive), """
        THE CONTROL. This build states directives when something advances a \
        dispatch — so the silence asserted below is a decision rather than the \
        silence of a build that states none anywhere. \(alive)
        """)
        #expect(fact("state", in: settled) == "succeeded", "\(settled)")
        #expect(!states(NextCall.droppedBytes, in: settled), """
        nothing was lost, so the fact the other arms derive from is absent here. \
        \(settled)
        """)
        #expect(spokenOnStdout(settled).contains(nextCallPayload("a short and complete answer")),
                "and the whole answer really is inline. \(settled)")
        #expect(!directs(settled), """
        Nothing remains to fetch, so there is no call to name. Directing a caller \
        to `output` here would send them for something they are already holding — \
        and the day the truncation defect is fixed, this is the arm that stops \
        cowork emitting a call nobody needs. \(settled)
        """)
        #expect(page.count > 0, "the page exists; it simply holds nothing new")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.an_ending_directs_to_output_only_when_bytes_remain
