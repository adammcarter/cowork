//: @use-case:dispatch.next_call.a_stopped_worker_reports_its_own_declared_reason
import Foundation
import Testing

/// The journey for `dispatch.next_call.a_stopped_worker_reports_its_own_declared_reason`.
///
/// **RED's first pass asserted only that these two say nothing, and a build that
/// says nothing at all satisfies that perfectly.** Round one, finding 5 is why
/// this is its own row: terminality establishes that the worker is gone, and
/// nothing whatever about whether the work is done. A caller reading silence as
/// "there is nothing to do" stops on a `needs_input` — the one state whose name
/// establishes that required input was never satisfied.
///
/// ```
///   needs-input: <the worker's own reason>      no directive, and NOT silence
///   blocked:     <the worker's own reason>
/// ```
///
/// **And no more than that.** Round two, finding 7 cut the design's own first
/// answer, which said "something outside cowork must happen" and "the agent asks
/// the person". Cowork establishes neither. It knows the worker stopped and what
/// it said about stopping; that no cowork call could advance this, and that a
/// person is the right actor, are both inventions. Reporting the declaration is
/// what cowork has.
@Suite
struct AStoppedWorkerReportsItsOwnDeclaredReasonJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// The two terminal declarations and the key each reports under.
    enum Stop: String, CaseIterable, Sendable {
        case needsInput = "needs_input"
        case blocked

        var key: String {
            switch self {
            case .needsInput: NextCall.needsInput
            case .blocked: NextCall.blocked
            }
        }

        /// The worker's own words, and conspicuously the worker's — a build
        /// that substituted a sentence of cowork's own would fail on the text
        /// rather than on the key.
        var reason: String {
            "\(nextCallPayload("the worker's own account")) of \(rawValue)"
        }
    }

    @Test(arguments: Stop.allCases)
    func `a worker that stopped reports why, and names no call`(_ stop: Stop) throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let name = "declarer-\(stop.rawValue)"
        let declaring = stage.interactiveBackend(
            name, running: try stage.script(name, terminallyDeclaringSessionWorker(
                stop.rawValue, reason: stop.reason,
                question: stop == .needsInput ? "which schema?" : nil)))
        let control = stage.backend(
            "control", running: try stage.script("control",
                                                 loiteringWorker(recording: pids, seconds: 30)))
        let environment = try stage.configured(declaring + control)

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("turn one"), "backend": name,
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { replies in .call(id: 4, "dispatch_status", ["id": minted(replies, at: 2)]) },
            { _ in .call(id: 5, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("still going"), "backend": "control",
                          "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let ended = try #require(replies[3]).text
        let read = try #require(replies[4]).text
        let alive = try #require(replies[5]).text

        #expect(directs(alive), """
        THE CONTROL. This build states directives when something advances a \
        dispatch, so the absent one below is a decision. \(alive)
        """)
        #expect(fact("state", in: ended) == stop.rawValue,
                "the staging holds: the worker declared it and cowork wrote it. \(ended)")

        // The half RED missed the first time.
        #expect(fact(stop.key, in: ended) == stop.reason, """
        Silence here is what makes a caller stop on a `\(stop.rawValue)` — the \
        state that establishes required input was never satisfied. The worker \
        said why it stopped and cowork is holding that sentence; not passing it \
        on is cowork withholding the only thing it has. \(ended)
        """)
        #expect(fact(stop.key, in: read) == stop.reason,
                "and `status` reports it just the same. \(read)")

        #expect(!directs(ended), """
        No CALL, though — the worker is gone, and naming one would send an agent \
        to talk to a process that exited minutes ago. Reporting the declaration \
        is what cowork has; anything about who should act is invention. \(ended)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.a_stopped_worker_reports_its_own_declared_reason
