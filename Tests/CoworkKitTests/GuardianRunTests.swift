@testable import CoworkKit
import Foundation
import Testing

/// Where the decision becomes a process. These are the only tests that need a
/// real child, so they are the only ones that pay for one.
///
/// They were `ProcessSpawnerTests` until the guardian took the syscalls over.
/// The subject did not change — what a worker is born with, what bounds it, and
/// what is left running when it goes — only the thing that performs it.
@Suite
struct GuardianRunTests {
    private let directory: URL
    private let received: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("guardian-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        received = directory.appendingPathComponent("received")
    }

    @Test func `runs the command and puts the task on its stdin`() async throws {
        _ = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "cat > \(received.path)"],
                       stdin: Data("the task, verbatim".utf8)))

        #expect(contentsOfReceived(within: .seconds(5)) == "the task, verbatim")
    }

    @Test func `throws when the command is not there to run`() async {
        await #expect(throws: (any Error).self) {
            _ = try await runWorker(
                Invocation(executable: "\(directory.path)/absent", arguments: [],
                           stdin: Data("work".utf8)))
        }
    }

//: @use-case:dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles
    // MARK: What the child is born with — ADR 006, ADR 022

    @Test func `spawns the child with exactly the declared handles and a clean signal mask`() async throws {
        // ADR 022 clause 4. `posix_spawn` otherwise hands a child every
        // descriptor this process holds — so one dispatch's spawn captures
        // whatever another had open, and holds it for the captor's whole life.
        // The legacy measured both directions corrupting a report: a captured
        // stdin read end means a write to a departed worker still succeeds; a
        // captured stdout write end means that pipe never reaches EOF.
        //
        // Tested by holding a descriptor open here and asking the child to read
        // it BY NUMBER — counting the child's own handles proves nothing,
        // because a child opens handles of its own.
        let secret = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-fd-\(UUID().uuidString)")
        try "the parent's private file".write(to: secret, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: secret) }

        let held = open(secret.path, O_RDONLY)
        #expect(held >= 0)
        defer { close(held) }

        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "cat <&\(held) 2>&1 || echo NOT-INHERITED; "
                           + "python3 -c 'import signal; print(\"blocked:\", "
                           + "sorted(signal.pthread_sigmask(signal.SIG_BLOCK, [])))'"]))
        let child = run.standardOutput.text

        #expect(child.contains("NOT-INHERITED"))
        #expect(!child.contains("the parent's private file"),
                "a descriptor this process holds is not the child's to read")
        // No signal blocked: an inherited mask makes a worker unkillable by
        // the very signal cancellation uses.
        #expect(child.contains("blocked: []"))
    }

    @Test func `puts each worker in its own process group`() async throws {
        // The unit that containment acts on (ADR 022 clause 6). Without it a
        // worker shares cowork's group, and killing the group kills cowork too —
        // so there is no way to stop a worker without stopping the tool.
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "ps -o pgid= -p $$"]))

        let childGroup = Int32(run.standardOutput.text.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(childGroup != nil)
        #expect(childGroup != getpgrp(), "a worker leads its own group, never cowork's")
    }

    @Test func `a worker does not outlive the run that started it`() async throws {
        // The failure this scope exists for, measured on the real product: a
        // killed cowork left `sleep` running with nothing owning it.
        //
        // A grandchild that outlives its parent shell is the ordinary shape of
        // an agent CLI, so the group is what has to go — not just the child.
        let marker = "cowork-orphan-\(UUID().uuidString)"
        _ = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "(sleep 30 && echo \(marker)) & exit 0"]))

        #expect(survivors(matching: marker) == "0",
                "the run returned, so nothing it started may still be going")
    }
//: @use-case:end dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles

    @Test func `builds the child environment explicitly, inheriting nothing wholesale`() async throws {
        // The unit test above decides the allow-list; this proves it actually
        // reaches a real child. Both are needed: one is the rule, the other is
        // whether the spawn honours it.
        setenv("COWORK_TEST_LEAK", "a variable no row declared", 1)
        defer { unsetenv("COWORK_TEST_LEAK") }

        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "env"],
                       environment: ["OPENCODE_MODEL": "omlx/Ornith-1.0-9B-4bit"]))
        let child = run.standardOutput.text

        #expect(child.contains("OPENCODE_MODEL=omlx/Ornith-1.0-9B-4bit"),
                "what the row declared arrives")
        #expect(!child.contains("COWORK_TEST_LEAK"),
                "and what nobody declared does not, however cowork's own process was started")
        #expect(child.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"),
                "the reviewed PATH, not the one this test process inherited")
    }

    // MARK: The total deadline — ADR 019, ADR 018 clause 8

    @Test func `ends a worker that never finishes at its deadline`() async throws {
        // The failure this scope exists for: a worker that never exits would
        // otherwise be held for ever with nothing able to end it.
        // ADR 019 clause 4 — every dispatch has a total ceiling.
        let started = ContinuousClock.now
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 8"]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(ContinuousClock.now - started < .seconds(5), "it returns rather than waiting out the worker")
        #expect(run.reachedDeadline)
        #expect(run.terminatedBySignal, "it was killed, so it is not reported as having exited on its own")
    }

    @Test func `bounds a worker that never reads the task it was given`() async throws {
        // Found by review, not by the tests above: the deadline only starts
        // once the task has been handed over, and handing it over BLOCKS. A
        // task larger than a pipe will hold (64KiB on Darwin) sits in that
        // write until someone reads it — so a worker that never reads its own
        // stdin hangs the call before the ceiling has begun to apply.
        //
        // Not a hypothetical shape: a wedged agent CLI that never gets as far
        // as reading its prompt is exactly the case the deadline is for, and
        // every real brief is far larger than a pipe.
        let started = ContinuousClock.now
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 8"],
                       stdin: Data(repeating: UInt8(ascii: "x"), count: 1 << 20)),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(run.reachedDeadline)
    }

    @Test func `a worker that finished in time keeps its own outcome`() async throws {
        // ADR 019 clause 10 and ADR 018 clause 6. A generous ceiling must not
        // colour the ending of work that completed under it — otherwise every
        // report carries a deadline that had nothing to do with it.
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "echo done; exit 3"]),
            within: ExecutionBound(total: .seconds(30)))

        #expect(!run.reachedDeadline)
        #expect(run.exitStatus == 3)
        #expect(!run.terminatedBySignal)
        #expect(run.standardOutput.text.contains("done"))
    }

    @Test func `keeps what the worker said before its deadline`() async throws {
        // ADR 020 clause 6 — cowork does not discard a transcript because the
        // run ended badly. A worker that produced most of an answer and then
        // wedged is exactly the case where the caller most needs to see it.
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "echo the-part-it-finished; sleep 8"]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.standardOutput.text.contains("the-part-it-finished"))
    }

    @Test func `a deadline takes the whole group, not only the child`() async throws {
        // The same reason containment kills the group: an agent CLI's real work
        // is usually a grandchild, and a deadline that leaves it running has
        // not bounded anything.
        let marker = "cowork-deadline-\(UUID().uuidString)"
        let started = ContinuousClock.now
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "(sleep 30 && echo \(marker)) & sleep 8"]),
            within: ExecutionBound(total: .milliseconds(500)))

        // Without this the test passes for the wrong reason: waiting the worker
        // out and then killing its group on the way home would also leave no
        // survivors. The claim is that the DEADLINE took the group.
        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(run.reachedDeadline)

        #expect(survivors(matching: marker) == "0")
    }

    // MARK: Stopping a worker civilly — ADR 022 clause 6

    @Test func `asks a worker to stop before making it`() async throws {
        // ADR 022 clause 6: SIGTERM, a bounded grace, then SIGKILL. Cowork went
        // straight to SIGKILL, which no process can handle — so a worker was
        // never given the chance to flush a partial answer or stop the children
        // it had started. The evidence a report carries is worse for it.
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "trap 'echo stopping-cleanly; exit 0' TERM; "
                           + "echo working; while true; do sleep 0.05; done"]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.standardOutput.text.contains("stopping-cleanly"),
                "the worker was asked, and had time to answer")
    }

    @Test func `makes a worker that ignores the asking`() async throws {
        // The other half, and why the grace is bounded: a worker that traps
        // SIGTERM and does nothing must not thereby become unkillable. The
        // ceiling would mean nothing if declining to stop were an option.
        let started = ContinuousClock.now
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "trap '' TERM; while true; do sleep 0.05; done"]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(ContinuousClock.now - started < .seconds(10), "the grace is bounded, not indefinite")
    }

    // MARK: The mark a worker carries — ADR 022 clause 7

    @Test func `marks a worker as cowork's, and with which dispatch`() async throws {
        // Clause 7: process-group membership is necessary but not sufficient,
        // because a vendor CLI can put a helper in another group or let launchd
        // adopt it. An exec-time mark is what still identifies such a process as
        // this dispatch's when the group no longer does.
        //
        // Reserved as a protected key from the start, so no configuration row
        // can forge one — but nothing ever set it, which made the protection
        // the only half that existed.
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "env"]),
            markedAs: DispatchID(value: "d_MARKED"))

        #expect(run.standardOutput.text.contains("COWORK_DISPATCH_ID=d_MARKED"))
    }

    // MARK: Delivering the task down the pipe

    @Test func `never reports success for a partly delivered task`() { unimplemented() }

    @Test func `fails only the dispatch whose oversized task went unread`() { unimplemented() }

    // `catches a workspace swapped after resolution` stood here and is deleted
    // rather than built. It reserved DETECTION of a directory replaced between
    // resolution and the spawn — but the worker is now put into the directory
    // OBJECT rather than sent to its name, so there is no swap to catch and no
    // detection event to assert on. `InitialWorkingDirectoryTests` performs
    // exactly that swap and watches a real worker land in the original.
    //
    // Recorded rather than silently removed, because the placeholder count is
    // this repo's alarm bell for a decision moving by accident. This one moved
    // on purpose.

    private func contentsOfReceived(within timeout: Duration) -> String? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let contents = try? String(contentsOf: received, encoding: .utf8), !contents.isEmpty {
                return contents
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return nil
    }

    /// How many processes still answer to this marker. Asked of the system
    /// rather than of cowork, because what is being checked is precisely what
    /// cowork's own bookkeeping cannot see.
    private func survivors(matching marker: String) -> String {
        let counting = Process()
        counting.executableURL = URL(fileURLWithPath: "/bin/sh")
        counting.arguments = ["-c", "pgrep -f '\(marker)' | wc -l"]
        let pipe = Pipe()
        counting.standardOutput = pipe
        try? counting.run()
        counting.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
