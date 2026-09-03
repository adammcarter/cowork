//: @use-case:dispatch.detach.an_attached_worker_that_outlives_its_owner_is_stopped#journey
import Darwin
import Foundation
import Testing

/// The next cowork stops the attached workers the last one left running.
///
/// **Measured 2026-09-03, twice.** A cowork replaced at 22:39 left three
/// attached cursor workers running under launchd with records that said
/// `cancelled`. The sweep that stops such a worker landed at 23:12 — and could
/// not have stopped these, because an attached record named no worker: only a
/// detached run wrote its pid and start time down, on the belief that an
/// attached worker's identity had a better home than a file. So the fix that
/// shipped was a fix for a case that never arose. This journey is the one that
/// would have failed against it.
///
/// It drives two real cowork processes over one records root, the way the
/// defect happened: the first starts a quiet attached worker and is killed; the
/// second starts up, sweeps, and the worker must be gone.
@Suite struct AReplacedCoworkStopsTheAttachedWorkersItLeftJourney {

    @Test func `an attached worker a dead cowork left is stopped by the next one`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("worker-pids")
        // QUIET. A worker that writes dies of SIGPIPE at its next write once its
        // parent's pipe is gone, which is the whole reason this defect hid: the
        // survivors were the ones that had nothing to say for an hour.
        let environment = try stage.configured(stage.backend(
            "quiet", running: try stage.script("quiet", """
            #!/bin/sh
            echo $$ >> \(pids)
            exec sleep 300
            """)))

        let first = try PostedClient(environment: environment, mode: "stdio")
        first.post(Message.call(id: 1, "dispatch_start", [
            "task": "sit quietly", "backend": "quiet",
            "workspace": NSNull(), "intent": "Outlive the cowork that started me"]))
        let minted = try #require(first.reply(to: 1, within: 20))
        let identifier = dispatchIdentifier(in: minted.text)
        #expect(!identifier.isEmpty)

        let worker = try waitForPid(recordedIn: pids, within: 10)
        #expect(kill(worker, 0) == 0, "the worker never started")

        // THE COWORK DIES. SIGKILL, so nothing it would do on the way out — no
        // shutdown, no cancel, no reap — can be what stops the worker.
        kill(first.processID, SIGKILL)
        usleep(500_000)
        #expect(kill(worker, 0) == 0, """
            the worker died with its parent, so this journey is not exercising the case it \
            exists for. The defect is a worker that SURVIVES.
            """)

        // THE NEXT COWORK. Its startup sweep is the fix under test.
        let second = try PostedClient(environment: environment, mode: "stdio")
        defer { second.stop() }
        second.post(Message.call(id: 1, "dispatch_status", ["id": identifier]))
        let status = try #require(second.reply(to: 1, within: 20)).text

        #expect(fact("state", in: status) == "cancelled", "\(status)")

        let deadline = Date().addingTimeInterval(10)
        while kill(worker, 0) == 0, Date() < deadline { usleep(100_000) }
        #expect(kill(worker, 0) != 0, """
            the record says cancelled and the worker is still running. The sweep found a \
            record that named nobody, because an attached run never wrote its worker down — \
            so the fix that stops orphans had nothing to stop.
            """)
    }

    /// The sibling that keeps this honest: a worker whose pid has been reused
    /// by a stranger is not signalled. Proven at the unit layer against a
    /// staged kernel; here the property is that a live sweep signals ONLY the
    /// worker the record names and not the journey's own helper processes.
    @Test func `the next cowork signals only the worker the record names`() throws {
        let stage = try JourneyStage()
        let pids = stage.path("worker-pids")
        let environment = try stage.configured(stage.backend(
            "quiet", running: try stage.script("quiet", """
            #!/bin/sh
            echo $$ >> \(pids)
            exec sleep 300
            """)))

        // A bystander in its own group, alive across both coworks.
        let bystander = Process()
        bystander.executableURL = URL(fileURLWithPath: "/bin/sleep")
        bystander.arguments = ["300"]
        try bystander.run()
        defer { bystander.terminate() }

        let first = try PostedClient(environment: environment, mode: "stdio")
        first.post(Message.call(id: 1, "dispatch_start", [
            "task": "sit quietly", "backend": "quiet",
            "workspace": NSNull(), "intent": "Be the only one stopped"]))
        _ = try #require(first.reply(to: 1, within: 20))
        let worker = try waitForPid(recordedIn: pids, within: 10)
        kill(first.processID, SIGKILL)
        usleep(500_000)

        let second = try PostedClient(environment: environment, mode: "stdio")
        defer { second.stop() }
        second.post(Message.call(id: 1, "dispatch_list", ["scope": "global"]))
        _ = try #require(second.reply(to: 1, within: 20))

        let deadline = Date().addingTimeInterval(10)
        while kill(worker, 0) == 0, Date() < deadline { usleep(100_000) }
        #expect(kill(worker, 0) != 0, "the orphan was not stopped")
        #expect(bystander.isRunning, "a process that was never cowork's was signalled")
    }
}

private func waitForPid(recordedIn file: String, within seconds: TimeInterval) throws -> pid_t {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if let text = try? String(contentsOfFile: file, encoding: .utf8),
           let line = text.split(separator: "\n").last, let pid = pid_t(line) {
            return pid
        }
        usleep(50_000)
    }
    throw JourneyFailure("the worker never recorded its pid")
}

private struct JourneyFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
//: @use-case:end dispatch.detach.an_attached_worker_that_outlives_its_owner_is_stopped#journey
