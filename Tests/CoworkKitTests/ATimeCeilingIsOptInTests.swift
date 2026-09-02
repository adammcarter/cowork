@testable import CoworkKit
import Foundation
import Testing

/// A worker runs as long as its work takes, unless a row says otherwise.
///
/// The standing hour was a number nobody chose. It was written when `dispatch`
/// blocked the caller, and the reason given for it — "unbounded is not one of
/// the options, because the dispatch call blocks and an unbounded worker takes
/// the caller with it" — stopped being true when `dispatch` began answering
/// immediately with a `wait` hint. What survived the change was the hour, and an
/// agent doing three hours of real work was stopped at sixty minutes by a
/// ceiling that existed to protect a caller nothing was holding.
///
/// ```
///   DECLARED     timeout_seconds = 90   →  the worker is stopped at 90s, and
///                                          the ending names the bound
///   NOT DECLARED (nothing)              →  there is no deadline at all. Not a
///                                          large one: ABSENT, so `timed_out`
///                                          can never be produced by a bound
///                                          nobody chose.
/// ```
///
/// The same holds for a conversation's three bounds. `turn_seconds`,
/// `input_wait_seconds` and `total_seconds` are each opt-in on their own, so a
/// session that declares one is bounded by that one and by nothing else.
//: @use-case:dispatch.lifecycle.a_time_ceiling_is_opt_in
@Suite
struct ATimeCeilingIsOptInTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    // MARK: The row's own ceiling

    @Test func `a row that declares no timeout gets no ceiling at all`() throws {
        let file = try read("""
        [cli.patient]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        """)

        #expect(file.backends["patient"]?.bound.total == nil, """
        a row that said nothing about time was given a ceiling anyway. A default \
        ceiling is a limit nobody chose, and the work it stops is real work \
        that was still going.
        """)
    }

    @Test func `a row that declares a timeout is bounded by exactly that`() throws {
        // The other half, and the one that keeps the first honest. Removing the
        // default must not remove the opt-in with it.
        let file = try read("""
        [cli.brisk]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"
        timeout_seconds = 90
        """)

        #expect(file.backends["brisk"]?.bound.total == .seconds(90))
    }

    @Test func `a live worker under an undeclared ceiling has no deadline to reach`() async throws {
        // The behavioural half of the first test: not merely that the number is
        // absent from the descriptor, but that the worker running under it is
        // genuinely running with nothing counting down. `untilCeiling` is what
        // the registry asks before it waits anything out, so nil there is the
        // whole claim — nothing to sleep until, and nothing to expire.
        let file = try read("""
        [cli.patient]
        executable = "/bin/sh"
        args = ["-c", "sleep 30"]
        task_delivery = "stdin_raw"
        """)
        let backend = try #require(file.backends["patient"])

        let guardian = Guardian(invocation: Invocation(executable: backend.executable,
                                                       arguments: backend.arguments),
                                workspace: nil, bound: backend.bound,
                                mark: nil, channel: nil,
                                control: RealProcessControl(),
                                events: RealProcessEventSource())
        try await guardian.start()
        // Stopped by this test rather than left to its own `sleep 30`: a
        // fixture worker that outlives its suite is a process leak, and the
        // whole point of this row is that nothing else will ever stop it.
        defer { Task { _ = await guardian.terminate(.cancelled) } }

        #expect(await guardian.untilCeiling == nil, """
        a worker whose row declared no timeout is counting down to something. \
        Whatever number that is, nobody chose it.
        """)
    }

    // MARK: What cowork is waiting out, and what it is not

    private func dispatcher(_ registry: Registry, _ backend: Descriptor) -> Dispatcher {
        Dispatcher(configuration: Configuration(backends: ["worker": backend]),
                   registry: registry, control: RealProcessControl(),
                   events: { RealProcessEventSource() },
                   workspaces: FileSystemWorkspaces())
    }

    private func records() throws -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("opt-in-ceiling-\(UUID().uuidString)"))
    }

    @Test func `nothing waits out a ceiling for a worker that was given none`() async throws {
        // The seam the old default is actually visible through. Waiting the
        // ceiling out is the registry's job, and it is asked to start only when
        // there is one — so "no deadline" is observable in one call rather than
        // by outliving an hour. Restore the default and this goes red at once:
        // a supervisor appears, sleeping against a number nobody wrote.
        let registry = Registry(records: try records(), owner: Epoch(value: "epoch-opt-in"))
        let backend = Descriptor(executable: "/bin/sh", arguments: ["-c", "sleep 30"],
                                 taskDelivery: .argv)
        let id = try await dispatcher(registry, backend)
            .dispatch(task: "go", backend: "worker", workspace: .unconfined)

        // Long enough for the launch to have finished. Well past nothing, and
        // nowhere near any ceiling that could have been imposed.
        try await Task.sleep(for: .milliseconds(500))

        #expect(await registry.isLive(id), "the worker is not even running; this proves nothing")
        #expect(await registry.isSupervising(id) == false, """
        something is waiting out a ceiling for a worker whose row declared none. Whatever it \
        expires at, the `timed_out` it produces will name a bound nobody chose.
        """)

        await registry.shutdown()
    }

    @Test func `a declared ceiling still stops the worker and still names itself`() async throws {
        // The regression guard on the opt-in path, and the reason the first
        // test is not simply "deadlines were deleted". A user who asks for a
        // limit still gets one, and the ending still says which bound expired
        // rather than reporting the work as having failed.
        let registry = Registry(records: try records(), owner: Epoch(value: "epoch-opt-in"))
        let backend = Descriptor(executable: "/bin/sh", arguments: ["-c", "sleep 30"],
                                 taskDelivery: .argv,
                                 bound: ExecutionBound(total: .milliseconds(200),
                                                       grace: .milliseconds(50)))
        let id = try await dispatcher(registry, backend)
            .dispatch(task: "go", backend: "worker", workspace: .unconfined)

        #expect(await registry.isSupervising(id), """
        a row that DECLARED a ceiling has nothing waiting it out, so its limit will never fire.
        """)

        let settled = await registry.wait(id, for: .seconds(10))
        _ = settled
        let record = try #require(try await registry.record(id))

        #expect(record.state == .timedOut, """
        a worker under a declared 200ms ceiling ran on: \(record.state.rawValue)
        """)
        #expect(record.verdict?.cause == .timedOut(limit: .total, phase: nil), """
        the ending does not name the bound that expired: \
        \(record.verdict.map { "\($0)" } ?? "no verdict")
        """)
        #expect(record.verdict?.diagnostics.contains("deadline") == true, """
        the ceiling's own ending does not say a deadline caused it: \
        \(record.verdict.map { "\($0)" } ?? "no verdict")
        """)

        await registry.shutdown()
    }

    // MARK: The conversation's three bounds

    @Test func `a session that declares no bounds waits indefinitely on all three`() throws {
        let file = try read("""
        [cli.talker]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"

          [cli.talker.session]
          driver = "resume-per-turn"
        """)
        let bounds = try #require(file.backends["talker"]?.session?.bounds)

        #expect(bounds.turn == nil, "a turn nobody bounded is being timed anyway")
        #expect(bounds.inputWait == nil, """
        a conversation waiting for a human is on a clock nobody set. A person is \
        slow, not a hang, and an hour is cowork deciding how long they may think.
        """)
        #expect(bounds.total == nil, "a conversation nobody bounded is being timed anyway")
    }

    @Test func `a session bounds exactly the one thing it declares`() throws {
        // Each of the three is its own opt-in. Declaring one must not conjure
        // the other two, and must not leave the declared one unbounded either.
        let file = try read("""
        [cli.talker]
        executable = "/bin/sh"
        args = ["-c", "work"]
        task_delivery = "stdin_raw"

          [cli.talker.session]
          driver = "resume-per-turn"
          input_wait_seconds = 5
        """)
        let bounds = try #require(file.backends["talker"]?.session?.bounds)

        #expect(bounds.inputWait == .seconds(5))
        #expect(bounds.turn == nil, "declaring one bound conjured another")
        #expect(bounds.total == nil, "declaring one bound conjured another")
    }
}
//: @use-case:end dispatch.lifecycle.a_time_ceiling_is_opt_in
