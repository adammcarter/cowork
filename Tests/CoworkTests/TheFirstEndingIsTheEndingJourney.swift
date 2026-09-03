import Foundation
import Testing

/// The journey for `dispatch.lifecycle.the_first_ending_is_the_ending`.
///
/// The row claims the ending a dispatch gets is the first one committed, that it
/// is immutable afterwards, and that a later claimant is told which ending won
/// rather than that nothing happened.
///
/// Below the transport a second claim is a function call somebody chooses to
/// make. Here it is what actually happens in an unlucky moment: a worker
/// finishing on its own account while a caller is asking for it to stop, with
/// both claims arriving at one record through the machinery that really carries
/// them. That is the case the rule exists for, and only a real run produces it.
///
/// One outcome is proven in a suite of its own. That many claimants arriving at
/// once still produce one ending needs claimants in different processes, which
/// is `OneEndingAcrossTwoProcessesJourney`.
@Suite
struct TheFirstEndingIsTheEndingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    @Test func `a second request to stop is answered with the ending that already won`() throws {
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(
            stage.backend("loiterer", running: try stage.script("loiterer",
                                                                loiteringWorker(recording: pids))))

        let stopped = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "loiter", "backend": "loiterer", "workspace": NSNull()]) },
            { replies in
                _ = processesRecorded(in: pids)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
            { replies in .call(id: 4, "dispatch_cancel", ["id": identifier(replies[2])]) },
            { replies in .call(id: 5, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let first = try #require(stopped[3]).text
        let second = try #require(stopped[4])
        let after = try #require(stopped[5]).text

        #expect(first.contains("state: cancelled"))
        #expect(!second.isError,
                "asking again is not a mistake; the caller wanted it stopped and it is stopped")
        #expect(second.text == after,
                "the second claim changed nothing at all — the record it was handed is the record")
        #expect(second.text.contains("state: cancelled"),
                "and it was told which ending stood, rather than that nothing happened")
        #expect(after.components(separatedBy: "diagnostic: cancelled.requested").count == 2,
                "one ending, so one account of it — a second claim was discarded, not applied")
    }

    @Test func `a worker finishing as it is asked to stop still ends exactly once`() throws {
        // The unlucky moment the rule exists for: the worker's own exit and the
        // caller's cancellation reach one record at about the same instant.
        // Which of them wins is genuinely a matter of microseconds and is NOT
        // asserted; what is asserted is that a dispatch never ends twice, or
        // two different ways, whichever way it fell.
        let environment = try stage.configured(
            stage.backend("brief", running: try stage.script("brief", "sleep 0.4")))

        let raced = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "finish soon", "backend": "brief", "workspace": NSNull()]) },
            { replies in
                usleep(400_000)
                return .call(id: 3, "dispatch_cancel", ["id": identifier(replies[2])])
            },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { replies in .call(id: 5, "dispatch_status", ["id": identifier(replies[2])]) },
        ], environment: environment)

        let settled = try #require(raced[4]).text
        let read = try #require(raced[5]).text
        let endings = ["state: succeeded", "state: cancelled"].filter { read.contains($0) }

        #expect(endings.count == 1, "one ending, never two, and never two different ones")
        #expect(settled == read,
                "and once it stood it did not move underneath the caller reading it")
        #expect(read.contains("output: complete"),
                "whichever claim won also settled the evidence, exactly once")
    }
}
