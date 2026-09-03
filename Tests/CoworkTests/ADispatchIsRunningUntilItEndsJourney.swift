//: @use-case:dispatch.lifecycle.a_dispatch_is_running_until_it_ends
import Foundation
import Testing

/// The journey for `dispatch.lifecycle.a_dispatch_is_running_until_it_ends`.
///
/// The row claims the two answers an orchestrating agent has to be able to tell
/// apart: work that is still going, and an identifier that never named anything.
/// Confusing them is how an agent abandons live work, or waits for ever on work
/// that never existed.
///
/// A real process is what makes "running" mean anything. In a test that never
/// spawns, `running` is a value somebody assigned; here it is a state with a
/// worker behind it, reached by the same route a caller's own dispatch takes.
@Suite
struct ADispatchIsRunningUntilItEndsJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a dispatch cowork has just accepted is running, and has not ended`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let held = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let read = try #require(held[3]).text

        #expect(read.contains("state: running"))
        #expect(!read.contains("verdict:"),
                "nothing has ended it, so there is no ending to report")
        #expect(read.contains("output: pending"),
                "and the worker is still saying whatever it is going to say")
        #expect(processesRecorded(in: pids).contains { stillRunning($0) },
                "a worker really is there, which is what `running` is claiming")
    }

    @Test func `an identifier nobody wrote down is absent, never an empty record`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'")))
        let neverIssued = "d_\(UUID().uuidString)"

        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": neverIssued])],
                           environment: environment)
        let answer = try #require(read[2])

        #expect(answer.isError)
        #expect(answer.text.contains("refused: no such dispatch: \(neverIssued)"),
                "the caller is told which identifier meant nothing, rather than handed a blank")
        #expect(!answer.text.contains("state:"),
                "an empty record would read as a dispatch that exists and has done nothing")
    }
}
//: @use-case:end dispatch.lifecycle.a_dispatch_is_running_until_it_ends
