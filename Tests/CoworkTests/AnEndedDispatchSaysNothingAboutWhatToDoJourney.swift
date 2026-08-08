//: @use-case:dispatch.next_call.an_ended_dispatch_says_nothing_about_what_to_do
import Foundation
import Testing

/// The journey for `dispatch.next_call.an_ended_dispatch_says_nothing_about_what_to_do`.
///
/// **This is the half that has to be pinned hardest, and the design says so in
/// its own words.** An explicit `next: nothing` was offered and declined in
/// favour of quieter replies, which means absence carries meaning — and a build
/// that forgot to emit a directive at all is, from outside, indistinguishable
/// from a job that genuinely finished. Nothing else in the suite can catch that.
/// So every ending a real worker can reach is staged here, and every one of them
/// is asked what it says about what to do next. The answer is nothing.
///
/// The failure it guards is named in the design as the one the rule exists for:
/// **a directive that survives the ending it describes has an agent waiting on a
/// worker that finished.** A loop, entered by an agent doing exactly as it was
/// told.
///
/// **Every arm carries a live CONTROL, and it is not decoration.** "There is no
/// directive here" is a claim that a build with no directive ANYWHERE satisfies
/// perfectly — including the build that exists today, before any of this is
/// written. So each arm keeps a second dispatch alive in the same session and
/// asserts that IT is being directed. That is what turns each silence from an
/// accident into a decision, and it is what makes these tests red now rather
/// than green-and-worthless.
///
/// Every arm also asserts the ending it reached BEFORE it asserts the silence,
/// so a build that reached no ending at all cannot pass by saying nothing.
@Suite
struct AnEndedDispatchSaysNothingAboutWhatToDoJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A backend whose worker stays up for the length of one journey, so every
    /// arm has something live to be directed about while it asserts silence
    /// about something that has ended.
    ///
    /// Short rather than long: cowork ends every worker it is holding on the way
    /// out, and a journey that leaves through the front door should not be
    /// waiting on a two-minute sleep to be reaped.
    private func control(recording pids: String) throws -> String {
        stage.backend("control",
                      running: try stage.script("control",
                                                loiteringWorker(recording: pids, seconds: 30)))
    }

    // MARK: The endings a one-shot worker reaches

    /// The three endings that need nothing but a worker and, for one of them, a
    /// ceiling. Parameterised rather than written out three times: the claim is
    /// identical and only the staging differs, and three near-duplicate cases
    /// are three places for one of them to quietly lose an assertion.
    enum Ending: String, CaseIterable, Sendable {
        /// It did the work and stopped.
        case succeeded
        /// The work's own doing, and answered differently from a ceiling.
        case failed
        /// Cowork stopped it. Terminal all the same, and a caller told to wait
        /// here would wait on a worker cowork itself killed.
        case timedOut = "timed_out"

        var worker: String {
            switch self {
            case .succeeded: NextCallWorkers.finishing(saying: nextCallPayload("all done"))
            case .failed: NextCallWorkers.failing(saying: nextCallPayload("it went wrong"))
            case .timedOut: "sleep 600"
            }
        }

        /// Only the ceiling arm gets one. A short ceiling on the other two would
        /// make every arm a race against the machine.
        var ceilingSeconds: Int? { self == .timedOut ? 2 : nil }
    }

    @Test(arguments: Ending.allCases)
    func `an ending a worker reached says nothing about what to do next`(_ ending: Ending) throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let name = "worker-\(ending.rawValue)"
        let script = try stage.script(name, ending.worker)
        let row = ending.ceilingSeconds.map {
            stage.backend(name, running: script, ceilingSeconds: $0)
        } ?? stage.backend(name, running: script)
        let controlRow = try control(recording: pids)
        let environment = try stage.configured(row + controlRow)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("an ending of its own"), "backend": name,
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 40]) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
            { _ in .call(id: 5, "dispatch",
                         ["task": nextCallPayload("still going"), "backend": "control",
                          "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let settled = try #require(replies[3]).text
        let read = try #require(replies[4]).text
        let alive = try #require(replies[5]).text

        #expect(directs(alive), """
        THE CONTROL. This build directs a caller when there is something to do — \
        so the two silences below are decisions rather than the silence of a \
        build that never emits a directive at all. \(alive)
        """)
        #expect(fact("state", in: settled) == ending.rawValue,
                "the staging holds: this really is the ending under test. \(settled)")
        #expect(!directs(settled), """
        `wait` already embedded everything there is to have — directing a caller \
        anywhere from here sends them for something they are already holding, or \
        back to a worker that is gone. \(settled)
        """)
        #expect(!directs(read), "and `status` says nothing about it either. \(read)")
        #expect(canaryIsAbsent)
    }

    // MARK: The ending cowork writes when a caller asks

    @Test func `a cancelled dispatch says nothing about what to do next`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("stop me"), "backend": "loiterer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "status", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 4, "cancel", ["id": minted(replies, at: 2)]) },
            { replies in .call(id: 5, "status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let live = try #require(replies[3]).text
        let after = try #require(replies[5]).text

        #expect(NextCall.liveStates.contains(fact("state", in: live) ?? ""),
                "it was genuinely going before it was stopped. \(live)")
        #expect(directs(live), """
        and it was genuinely being directed — without this, the silence below is \
        the silence of a build with no directive at all. \(live)
        """)
        #expect(fact("state", in: after) == "cancelled", "\(after)")
        #expect(!directs(after), """
        cowork's own ending, and there is nothing to do about it. \(after)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: The endings a worker DECLARES, from inside a live session

    /// The two terminal declarations, and one of them is the trap this whole
    /// slice is named after. A worker that says it needs a person has GONE; a
    /// worker between turns has not. `AwaitingInputIsRepliedToAndNeedsInputIsOverJourney`
    /// stages both at once and compares them; here they are asserted as what
    /// they plainly are — endings.
    @Test(arguments: ["needs_input", "blocked"])
    func `an ending a worker declared says nothing about what to do next`(_ stop: String) throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let name = "declarer-\(stop)"
        let declaring = stage.interactiveBackend(
            name, running: try stage.script(name, terminallyDeclaringSessionWorker(
                stop, reason: nextCallPayload("the worker's own account"),
                question: stop == "needs_input" ? "which schema?" : nil)))
        let controlRow = try control(recording: pids)
        let environment = try stage.configured(declaring + controlRow)

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": nextCallPayload("turn one"), "backend": name,
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "status", ["id": minted(replies, at: 2)]) },
            { _ in .call(id: 5, "dispatch",
                         ["task": nextCallPayload("still going"), "backend": "control",
                          "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let ended = try #require(replies[3]).text
        let read = try #require(replies[4]).text
        let alive = try #require(replies[5]).text

        #expect(directs(alive), "THE CONTROL — see the note on the suite. \(alive)")
        #expect(fact("state", in: ended) == stop,
                "the staging holds: the worker declared it and cowork wrote it. \(ended)")
        #expect(!directs(ended), """
        The worker is gone. A directive here would send an agent to talk to a \
        process that exited minutes ago — and `\(stop)` is the state whose NAME \
        most invites exactly that. \(ended)
        """)
        #expect(!directs(read), "\(read)")
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.an_ended_dispatch_says_nothing_about_what_to_do
