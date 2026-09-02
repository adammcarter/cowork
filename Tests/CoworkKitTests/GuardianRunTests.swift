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

    @Test(.timeLimit(.minutes(1)))
    func `ends a worker that never finishes at its deadline`() async throws {
        // The failure this scope exists for: a worker that never exits would
        // otherwise be held for ever with nothing able to end it.
        // ADR 019 clause 4 — every dispatch has a total ceiling.
        //
        // Proof is the joint outcome, not wall-clock. Under a parallel suite
        // the test process starves on its own blocking calls, so ContinuousClock
        // measures the scheduler rather than the product — a 500ms bound was
        // observed at ~7s wall while reachedDeadline and terminatedBySignal
        // still held. reachedDeadline alone is not enough: a natural exit in
        // the stop() race can still be reported as a deadline. terminatedBySignal
        // (wasSignalled / ExitStatus.killed) closes that hole. Together they
        // prove cowork ended a live worker at its ceiling.
        //
        // GIVEN UP: enforcement latency. A deadline that wrongly fired at ~20s
        // would now pass; the old <5s clock would have caught it. The 1-minute
        // timeLimit is only a harness backstop against waiting the worker out.
        // sleep 120 outlives that limit, so a pass cannot be "waited then reaped".
        let marker = "cowork-deadline-never-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        // `$0` carries the marker; compound command so exec-optimisation of
        // bare `sleep` cannot drop it from the argument list (see neighbour test).
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 120; true", marker]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.terminatedBySignal, "it was killed, so it is not reported as having exited on its own")
    }

    @Test(.timeLimit(.minutes(1)))
    func `bounds a worker that never reads the task it was given`() async throws {
        // Found by review, not by the tests above: the deadline only starts
        // once the task has been handed over, and handing it over BLOCKS. A
        // task larger than a pipe will hold (64KiB on Darwin) sits in that
        // write until someone reads it — so a worker that never reads its own
        // stdin hangs the call before the ceiling has begun to apply.
        //
        // Not a hypothetical shape: a wedged agent CLI that never gets as far
        // as reading its prompt is exactly the case the deadline is for, and
        // every real brief is far larger than a pipe.
        //
        // Same joint proof as the never-finishes case: wall-clock under load
        // measures the suite's scheduler, not the product. reachedDeadline AND
        // terminatedBySignal together prove the ceiling ended a still-live
        // worker rather than waiting it out (sleep 120 outlives the 1-minute
        // harness limit). GIVEN UP: enforcement latency in the band a <5s
        // clock used to bound — including a stall on the stdin handoff before
        // the ceiling starts, so long as the joint outcome arrives inside 1m.
        let marker = "cowork-deadline-unread-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        let run = try await runWorker(
            Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 120; true", marker],
                       stdin: Data(repeating: UInt8(ascii: "x"), count: 1 << 20)),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.terminatedBySignal, "it was killed, so it is not reported as having exited on its own")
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

    @Test(.timeLimit(.minutes(1)))
    func `keeps what the worker said before its deadline`() async throws {
        // ADR 020 clause 6 — cowork does not discard a transcript because the
        // run ended badly. A worker that produced most of an answer and then
        // wedged is exactly the case where the caller most needs to see it.
        //
        // Proof that the run ended by deadline is the joint outcome, not a
        // short sleep the suite can out-starve. Under parallel load the test
        // process was descheduled for >8s, so `sleep 8` finished on its own
        // and stop() returned reachedDeadline: false — a scheduling race that
        // looked like a product defect. sleep 120 outlives the 1-minute
        // harness limit, so a pass cannot be "waited then reaped".
        // reachedDeadline alone is not enough: a natural exit in the stop()
        // race can still be reported as a deadline. terminatedBySignal closes
        // that hole. The echo before the sleep is the point of this test and
        // must still be observable on the transcript.
        //
        // GIVEN UP: enforcement latency. A deadline that wrongly fired at ~20s
        // would now pass; wall-clock no longer bounds that band here.
        let marker = "cowork-deadline-partial-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        // `$0` carries the marker; compound command so exec-optimisation of
        // bare `sleep` cannot drop it from the argument list (see neighbour test).
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "echo the-part-it-finished; sleep 120; true", marker]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.terminatedBySignal, "it was killed, so it is not reported as having exited on its own")
        #expect(run.standardOutput.text.contains("the-part-it-finished"))
    }

    @Test(.timeLimit(.minutes(1)))
    func `a deadline takes the whole group, not only the child`() async throws {
        // The same reason containment kills the group: an agent CLI's real work
        // is usually a grandchild, and a deadline that leaves it running has
        // not bounded anything.
        //
        // Wrong-reason pass that must stay impossible: waiting the worker out
        // and then killing its group on the way home would also leave no
        // survivors. Wall-clock used to block that under a quiet machine, but
        // under parallel suite load ContinuousClock measures the scheduler
        // (observed ~7s for a 500ms bound while the product flags still held).
        // The joint claim is now: reachedDeadline AND terminatedBySignal (the
        // child was signalled, not a natural exit in the stop() race) AND no
        // survivors. sleep 120 on both the child and the grandchild outlives
        // the 1-minute harness limit, so a pass cannot be "waited then reaped".
        // GIVEN UP: enforcement latency — a deadline that wrongly fired at
        // ~20s would now pass; the old <5s clock would have caught it.
        let marker = "cowork-deadline-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "(sleep 120 && echo \(marker)) & sleep 120"]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.terminatedBySignal, "the deadline ended a live worker, not a natural exit")
        #expect(survivors(matching: marker) == "0")
    }

    // MARK: Stopping a worker civilly — ADR 022 clause 6

    @Test(.timeLimit(.minutes(1)))
    func `asks a worker to stop before making it`() async throws {
        // ADR 022 clause 6: SIGTERM, a bounded grace, then SIGKILL. Cowork went
        // straight to SIGKILL, which no process can handle — so a worker was
        // never given the chance to flush a partial answer or stop the children
        // it had started. The evidence a report carries is worse for it.
        //
        // The harness timeLimit does NOT bound a non-cancellable suspension —
        // measured: a never-resumed withCheckedContinuation hung past 240s
        // under @Test(.timeLimit(.minutes(1))), while a cancellable
        // Task.sleep of 90s was reported and terminated at 60s. Guardian's
        // settled() waits in withCheckedContinuation (waitForChange), so the
        // trait only names a breach; it cannot end these tests. What actually
        // bounds them is the worker's own mortality: sleep 120 & wait exits
        // on its own if no signal ever arrives, and when TERM does arrive
        // wait is interrupted so the trap can echo stopping-cleanly and exit 0
        // promptly — that promptness is the behaviour under test.
        // `$0` carries the marker so a leaked long-lived worker can be cleaned
        // up if a run is aborted before stop lands.
        let marker = "cowork-grace-stop-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "trap 'echo stopping-cleanly; exit 0' TERM; "
                           + "echo working; sleep 120 & wait", marker]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.standardOutput.text.contains("stopping-cleanly"),
                "the worker was asked, and had time to answer")
    }

    @Test(.timeLimit(.minutes(1)))
    func `makes a worker that ignores the asking`() async throws {
        // The other half, and why the grace is bounded: a worker that traps
        // SIGTERM and does nothing must not thereby become unkillable. The
        // ceiling would mean nothing if declining to stop were an option.
        //
        // Proof is the joint outcome, not wall-clock. The worker ignores
        // SIGTERM (trap '' TERM) so only SIGKILL can end it before its own
        // mortality — reachedDeadline AND terminatedBySignal together prove
        // that path. The harness timeLimit does NOT bound a non-cancellable
        // suspension — measured: a never-resumed withCheckedContinuation hung
        // past 240s under @Test(.timeLimit(.minutes(1))). Guardian's
        // settled() waits that way, so the trait only reports; what actually
        // bounds this test is the worker's own mortality (sleep 120 & wait).
        // Under parallel suite load ContinuousClock measured the scheduler
        // rather than the product (observed failures past 10s while the
        // product flags still held).
        //
        // GIVEN UP: enforcement latency. A grace that wrongly stretched to
        // ~20s would now pass; the old <10s clock would have caught it.
        let marker = "cowork-grace-ignore-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        // `$0` carries the marker so a leaked long-lived worker can be
        // cleaned up if a run is aborted before SIGKILL lands.
        let run = try await runWorker(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "trap '' TERM; sleep 120 & wait", marker]),
            within: ExecutionBound(total: .milliseconds(500)))

        #expect(run.reachedDeadline)
        #expect(run.terminatedBySignal, "SIGKILL after the bounded grace — not an exit of its own")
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

    @Test(arguments: [
        // 0 / 1MiB, read / ignored: the hand-over settles as a fact of its
        // own, not an inference from the exit. A task bigger than a pipe holds
        // (64KiB on Darwin) is every real brief, so "the worker exited zero"
        // and "the worker ever held its task" are different claims.
        (script: "cat > /dev/null; exit 0", taskBytes: 1 << 20,
         expected: FinalStatus.Delivery.complete),
        (script: "exit 0", taskBytes: 1 << 20, expected: FinalStatus.Delivery.fault),
        (script: "exit 0", taskBytes: 0, expected: FinalStatus.Delivery.complete),
        // THE KNOWN LIMIT, pinned so it is a stated boundary rather than a
        // surprise: a task small enough to fit the pipe buffer (64KiB on
        // Darwin) is `complete` even though the worker never read a byte of
        // it. The bytes left cowork's hands, which is the whole of what this
        // fact claims — `complete` is about the HAND-OVER and never about a
        // worker having held the brief. Nothing here can see the other end of
        // a buffer, and inventing a read would be exactly the invention the
        // three-valued fact exists to avoid.
        (script: "exit 0", taskBytes: 4096, expected: FinalStatus.Delivery.complete),
    ])
    func `the reap carries what became of the task hand-over`(
        script: String, taskBytes: Int, expected: FinalStatus.Delivery) async throws {
        // The writer thread's EPIPE used to be discarded on its own thread —
        // the fact existed for a microsecond in a place nothing recorded. The
        // reap is where it must come out, three-valued, so a conclude racing
        // the writer can say `undetermined` instead of guessing.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/bash", arguments: ["-c", script],
                                   stdin: Data(repeating: UInt8(ascii: "x"), count: taskBytes)),
            workspace: nil, bound: .unbounded,
            mark: DispatchID(value: "d_\(UUID().uuidString)"), channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery())
        try await guardian.start()
        _ = await guardian.settled()

        #expect(await guardian.completion?.delivery == expected)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

    @Test func `a hand-over nobody could settle in time is undetermined, never guessed`()
        async throws {
        // The third value, reachable at last. It used to live behind a
        // hard-coded 500ms that only a real race could cross, so the one
        // branch whose whole purpose is "the run is over and nobody can say"
        // was pinned by nothing. The bound is now named and injectable, on
        // `TeardownRunner.deadline`'s precedent.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/bash", arguments: ["-c", "exit 0"],
                                   stdin: Data(repeating: UInt8(ascii: "x"), count: 1 << 20)),
            workspace: nil, bound: .unbounded,
            mark: DispatchID(value: "d_\(UUID().uuidString)"), channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery(),
            // No time at all: the writer is still blocked on a pipe nobody is
            // draining when the reap asks.
            handOverBound: .zero)
        try await guardian.start()
        _ = await guardian.settled()

        #expect(await guardian.completion?.delivery == .undetermined, """
            not `fault`, which would blame a channel that may have been fine, and not \
            `complete`, which would vouch for bytes nobody saw leave
            """)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

    @Test func `an undetermined hand-over demotes a would-be success`() async throws {
        // ADR 001 clause 7, at its sharpest: absent evidence is never filled
        // in with success. The worker exited zero, and cowork cannot say its
        // brief ever left the pipe — so the run is `failed`, and the
        // diagnostic names the delivery as UNDETERMINED rather than as a
        // fault, because blaming the channel would be its own invention.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let records = try FileSystemDispatchRecords(
            root: directory.appendingPathComponent("records-\(UUID().uuidString)"))
        let registry = Registry(records: records, owner: Epoch(value: "epoch-undetermined"))
        let id = DispatchID()
        _ = try await registry.admit(DispatchRecord(id: id, backend: "ignorer",
                                                    task: "never read", workspace: nil))
        _ = try await registry.handedOver(id)
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/bash", arguments: ["-c", "exit 0"],
                                   stdin: Data(repeating: UInt8(ascii: "x"), count: 1 << 20)),
            workspace: nil, bound: .unbounded, mark: id, channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery(), handOverBound: .zero)
        await registry.attach(guardian, to: id)
        try await guardian.start()
        let run = await guardian.settled()

        await registry.observed(id, exit: .exited(code: run.exitStatus))
        let record = await registry.wait(id, for: .seconds(10))

        #expect(record?.state == .failed,
                "exit zero is not a success verdict over a brief cowork cannot vouch for")
        #expect(record?.verdict?.diagnostics.contains("task.delivery=undetermined") == true,
                "and the diagnostic says which of the two non-complete answers this was")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

    @Test func `never reports success for a partly delivered task`() async throws {
        // The verdict half. A worker that exited zero without reading its task
        // was judged a success on a brief it demonstrably never held — the
        // exit code was the only witness called (ADR 001 clause 7). The row
        // `dispatch.lifecycle.a_task_the_worker_never_took_is_not_a_success`
        // names the ending and the diagnostic this pins.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let records = try FileSystemDispatchRecords(
            root: directory.appendingPathComponent("records-\(UUID().uuidString)"))
        let registry = Registry(records: records, owner: Epoch(value: "epoch-unread-task"))
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: [
                "ignorer": Descriptor(executable: "/bin/bash", arguments: ["-c", "exit 0"],
                                      taskDelivery: .stdinRaw),
            ]),
            registry: registry, control: RealProcessControl(),
            events: { RealProcessEventSource() }, workspaces: FileSystemWorkspaces(),
            // Generous, so the RULE is what this test measures. The writer's
            // EPIPE lands microseconds after the reap on an idle machine and
            // can land past the production bound under parallel load, which
            // settles `undetermined` and turns a test about the verdict into a
            // race with a timer. Nothing about the assertion changes: the
            // ending is still `failed` and the diagnostic still names the
            // fault.
            handOverBound: .seconds(10))

        let id = try await dispatcher.dispatch(task: String(repeating: "x", count: 1 << 20),
                                               backend: "ignorer", workspace: .unconfined)
        let record = await registry.wait(id, for: .seconds(10))

        #expect(record?.state == .failed,
                "exit zero is not a success verdict over a task that never arrived")
        #expect(record?.verdict?.diagnostics.contains("task.delivery=fault") == true,
                "and the record says exactly why, as a measurement")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

//: @use-case:dispatch.start.a_large_task_to_a_dead_reader_kills_nothing
    @Test func `fails only the dispatch whose oversized task went unread`() async throws {
        // The blast radius. The EPIPE belongs to exactly one dispatch's
        // writer, and the fault it settles must land on that dispatch and no
        // other — a well-behaved sibling running beside it keeps its own
        // outcome untouched.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let records = try FileSystemDispatchRecords(
            root: directory.appendingPathComponent("records-\(UUID().uuidString)"))
        let registry = Registry(records: records, owner: Epoch(value: "epoch-unread-sibling"))
        let dispatcher = Dispatcher(
            configuration: Configuration(backends: [
                "reader": Descriptor(executable: "/bin/bash",
                                     arguments: ["-c", "cat > /dev/null; exit 0"],
                                     taskDelivery: .stdinRaw),
                "ignorer": Descriptor(executable: "/bin/bash", arguments: ["-c", "exit 0"],
                                      taskDelivery: .stdinRaw),
            ]),
            registry: registry, control: RealProcessControl(),
            events: { RealProcessEventSource() }, workspaces: FileSystemWorkspaces(),
            // The same clock, for the same reason: this test is about WHICH
            // dispatch pays, and a sibling settling `undetermined` under load
            // would fail it for a fact about scheduling rather than blast
            // radius.
            handOverBound: .seconds(10))
        let task = String(repeating: "x", count: 1 << 20)

        let reading = try await dispatcher.dispatch(task: task, backend: "reader",
                                                    workspace: .unconfined)
        let ignoring = try await dispatcher.dispatch(task: task, backend: "ignorer",
                                                     workspace: .unconfined)
        let read = await registry.wait(reading, for: .seconds(10))
        let ignored = await registry.wait(ignoring, for: .seconds(10))

        #expect(read?.state == .succeeded, "the dispatch that took its task keeps its outcome")
        #expect(ignored?.state == .failed, "the one that never did pays, and only it")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }
//: @use-case:end dispatch.start.a_large_task_to_a_dead_reader_kills_nothing

    // MARK: The survey at the end of a run — ADR 022 clauses 7, 8, 10, 11

    @Test func `a plain run earns a clean containment`() async throws {
        // The common case by miles: a worker that did its work, started
        // nothing exotic, and exited. Its record has always said `unchecked` —
        // true, and unearned. With the survey wired in, the ordinary dispatch
        // finally earns the word.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/bash", arguments: ["-c", "exit 0"]),
            workspace: nil, bound: .unbounded,
            mark: DispatchID(value: "d_\(UUID().uuidString)"), channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery())
        try await guardian.start()
        _ = await guardian.settled()

        #expect(await guardian.completion?.containment == .clean)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

    @Test func `an escapee that left the group is found by its mark and removed`() async throws {
        // R9, on the real product. The spike proved a helper can setsid within
        // microseconds of birth — out of the group before any ledger poll
        // could see it — so the exec-time mark scan is the mechanism that must
        // find it. The helper inherits COWORK_DISPATCH_ID with the rest of its
        // environment, which is the whole design.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let marker = "cowork-escapee-\(UUID().uuidString)"
        defer { removeSurvivors(matching: marker) }
        // The started-file is the witness that the escapee actually ran:
        // without it, "no survivors and clean" is also what a python3 that
        // failed to launch looks like — clean by absence, proving nothing.
        let witness = directory.appendingPathComponent("escapee-started")
        let escapee = """
        /usr/bin/python3 -c 'import os, sys, time
        if os.fork() == 0:
            os.setsid()  # leaves the dispatch group: \(marker)
            open(sys.argv[1], "w").write("started")
            time.sleep(15)
            os._exit(0)
        os._exit(0)' "\(witness.path)" &
        wait
        exit 0
        """
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/bash", arguments: ["-c", escapee]),
            workspace: nil, bound: .unbounded,
            mark: DispatchID(value: "d_\(UUID().uuidString)"), channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery())
        try await guardian.start()
        _ = await guardian.settled()

        #expect(waitForFile(witness, within: .seconds(5)),
                "the escapee provably started — otherwise a clean verdict proves nothing")
        #expect(await guardian.completion?.containment == .clean,
                "found by mark, identity-checked, removed: that is what clean now means")
        #expect(survivors(matching: marker) == "0",
                "the run settled, so the escapee the mark names must be gone")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

    @Test func `the survey for one dispatch does not touch its neighbour`() async throws {
        // R1, on real processes. Two live dispatches, two marks; ending one
        // must remove exactly its own worker. The exact-id mark match is the
        // only thing standing between this and a survey that treats every
        // cowork worker on the machine as its target.
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        let markerA = "cowork-neighbour-a-\(UUID().uuidString)"
        let markerB = "cowork-neighbour-b-\(UUID().uuidString)"
        defer {
            removeSurvivors(matching: markerA)
            removeSurvivors(matching: markerB)
        }
        func worker(_ marker: String, markedAs id: String) -> Guardian {
            Guardian(
                // `$0` carries the marker into the command line, where the
                // survivor count can see it. The compound command matters: a
                // bare `sleep 10` is exec-optimised by bash, and the exec
                // replaces the argument list the marker travels in.
                invocation: Invocation(executable: "/bin/bash",
                                       arguments: ["-c", "sleep 10; true", marker]),
                workspace: nil, bound: .unbounded,
                mark: DispatchID(value: id), channel: nil,
                control: RealProcessControl(), events: RealProcessEventSource(),
                discovery: RealProcessDiscovery())
        }
        let a = worker(markerA, markedAs: "d_\(UUID().uuidString)")
        let b = worker(markerB, markedAs: "d_\(UUID().uuidString)")
        try await a.start()
        try await b.start()

        // WAIT FOR THE NEIGHBOUR TO BE VISIBLE BEFORE TOUCHING ANYTHING.
        //
        // `start()` returns once the spawn is issued; `pgrep` cannot see the
        // process until its `exec` has replaced the argument list the marker
        // travels in. Sampling before that returns "0" — indistinguishable
        // from "the survey killed it" — and this test failed exactly that way
        // under full-suite load on 2026-08-15 while passing in isolation.
        //
        // A test whose red means EITHER "the rule broke" OR "the machine was
        // busy" is worse than no test: it teaches its own failures to be
        // explained away. So the precondition is asserted, not assumed.
        #expect(appeared(markerB), """
        the neighbour's worker never became visible, so nothing below could \
        distinguish a survey that spared it from one that killed it.
        """)

        let containmentA = await a.terminate(.cancelled)
        let neighbourSurvived = survivors(matching: markerB)
        _ = await b.terminate(.cancelled)   // the neighbour is cleaned up either way

        #expect(containmentA == .clean, "its own worker was surveyed and accounted for")
        #expect(neighbourSurvived == "1",
                "the neighbour's worker was not this survey's to touch")
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }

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

    /// Whether this file appears within the allowance — the witness that a
    /// staged helper actually ran, polled because it is written by a process
    /// nothing here can await.
    private func waitForFile(_ file: URL, within timeout: Duration) -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if FileManager.default.fileExists(atPath: file.path) { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return false
    }

    /// Kill whatever still answers to this marker. Cleanup for staged
    /// escapees, so a red assertion cannot leak a sleeper into the rest of the
    /// suite. The markers are minted UUIDs, so this can only ever hit the one
    /// test's own fixtures.
    private func removeSurvivors(matching marker: String) {
        let killing = Process()
        killing.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killing.arguments = ["-9", "-f", marker]
        try? killing.run()
        killing.waitUntilExit()
    }

    /// How many processes still answer to this marker. Asked of the system
    /// rather than of cowork, because what is being checked is precisely what
    /// cowork's own bookkeeping cannot see.
    /// Whether a marked worker has become visible to `pgrep` yet, within a
    /// deadline generous enough for a loaded machine.
    ///
    /// The deadline is not a retry that hides a failure: it bounds a
    /// PRECONDITION, and when it expires the test says the precondition was
    /// never met rather than reporting the rule as broken. Measured on this
    /// machine, a spawn becomes visible in single-digit milliseconds; five
    /// seconds is the load allowance, and the suite has been seen to deschedule
    /// a test for six to fourteen seconds under parallel load.
    private func appeared(_ marker: String, within seconds: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if survivors(matching: marker) != "0" { return true }
            usleep(5_000)
        }
        return false
    }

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
