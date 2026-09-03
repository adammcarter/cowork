@testable import CoworkKit
import Foundation
import Testing

/// A detached run, end to end, with its parent alive the whole time.
///
/// **The parent still holds it while it lives**, and that is not a compromise —
/// `setsid` changes the session and not the parentage, so a detached worker is
/// still this process's child and the ordinary wait, ceiling and cancel all keep
/// working. What changes is where the bytes come from and where the ending is
/// written down, and both have to be proved HERE, with nobody killed, before any
/// journey pays to kill anything: a seal that only works after a crash is a seal
/// with no way to tell a bug from the crash.
///
/// The one thing a caller must not be able to observe is which kind of run this
/// was. `dispatch_output` reads a sealed generation, and a generation sealed
/// from files has to be indistinguishable from one sealed from rings — same
/// format, same extents, same checksums — or every reader of a transcript grows
/// a second case.
@Suite
struct ADetachedRunSealsFromItsFilesTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("detached-seal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// One detached run, from start to reap, the way a dispatch does.
    private func run(_ arguments: [String], task: String? = nil,
                     within bound: ExecutionBound = .unbounded)
        async throws -> (run: CompletedRun, id: DispatchID, sinks: DetachedSinks) {
        let id = DispatchID()
        let sinks = DetachedSinks.of(id, under: root, task: task != nil)
        // The task goes on the INVOCATION, exactly as it does for an attached
        // run. Writing it to the file here would be the test doing the
        // guardian's job — and the guardian writes it before the spawn, so a
        // file planted first is one it overwrites.
        let guardian = Guardian(invocation: Invocation(executable: "/bin/sh",
                                                       arguments: arguments,
                                                       stdin: task.map { Data($0.utf8) }),
                                workspace: nil, bound: bound, mark: id, channel: nil,
                                control: RealProcessControl(),
                                events: RealProcessEventSource(),
                                detached: sinks)
        try await guardian.start()
        let completed = await guardian.settled()
        return (completed, id, sinks)
    }

    // MARK: The bytes

    @Test func `what a detached worker said reaches the caller`() async throws {
        let (completed, _, _) = try await run(["-c", "printf 'the answer'"])
        #expect(completed.standardOutput.text == "the answer")
    }

    /// **The property that lets a credentialled row detach.** A value the
    /// worker echoes is replaced in the sealed generation exactly as the ring
    /// would have replaced it, on both channels, straddling a chunk boundary,
    /// and counted. The raw file is not what is served.
    @Test func `a credential a detached worker echoes is redacted in what is sealed`() async throws {
        let secret = "sk-fake-detached-fixture-value-9f3a"
        let id = DispatchID()
        let sinks = DetachedSinks.of(id, under: root, task: false)
        // Long enough that the value crosses the redactor's 64 KiB read chunk.
        let padding = String(repeating: "x", count: 70_000)
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh", arguments: [
                "-c", "printf '%s%s%s' '\(padding)' '\(secret)' 'tail'; printf '%s' '\(secret)' >&2"]),
            workspace: nil, bound: .unbounded, mark: id, channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            redacting: .resolved(secret), detached: sinks)
        try await guardian.start()
        let completed = await guardian.settled()

        #expect(!completed.standardOutput.text.contains(secret), """
            the credential reached the sealed transcript. The ring replaces on the way in and \
            a detached worker bypasses the ring, so the file has to be redacted on the way out.
            """)
        #expect(completed.standardOutput.text.hasSuffix(
            String(decoding: CredentialRedaction.marker, as: UTF8.self) + "tail"))
        #expect(!completed.standardError.text.contains(secret), "stderr was not redacted")
        #expect(completed.standardOutput.redactions == 1)
        #expect(completed.standardError.redactions == 1)
    }

    @Test func `both channels are kept apart`() async throws {
        let (completed, _, _) = try await run(
            ["-c", "printf 'on stdout'; printf 'on stderr' >&2"])
        #expect(completed.standardOutput.text == "on stdout")
        #expect(completed.standardError.text == "on stderr")
    }

    @Test func `a detached worker is handed its task`() async throws {
        let (completed, _, _) = try await run(["-c", "cat"], task: "the brief, verbatim")
        #expect(completed.standardOutput.text == "the brief, verbatim")
    }

    // MARK: The ending

    @Test func `a detached worker's exit code is the caller's`() async throws {
        let (completed, _, _) = try await run(["-c", "exit 3"])
        #expect(completed.exitStatus == 3)
    }

    @Test func `a detached worker stopped by a signal is reported as signalled`()
        async throws {
        // What the PARENT'S WAIT says, which is a different question from what
        // the exit file says and is the one every existing verdict rule reads.
        // The wrapper is what the parent reaps, so a wrapper that merely passed
        // the number on would report a killed worker as one that exited 137 —
        // and `terminatedBySignal` would be false for every detached worker
        // anything ever stopped.
        let (completed, _, _) = try await run(["-c", "kill -9 $$"])
        #expect(completed.terminatedBySignal)
        #expect(completed.exitStatus == SIGKILL)
    }

    @Test func `the worker a later process must find is recorded at the spawn`()
        async throws {
        let id = DispatchID()
        let sinks = DetachedSinks.of(id, under: root, task: false)
        let guardian = Guardian(
            // Long enough that the assertion below is not the thing racing; the
            // POINT is that the answer holds after the worker is gone too, which
            // the settle beneath it proves.
            invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
            workspace: nil, bound: .unbounded, mark: id, channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery(), detached: sinks)
        try await guardian.start()
        let spawned = try #require(await guardian.recordedWorker)
        _ = await guardian.settled()
        // STILL THERE once the worker is a corpse and then reaped. A guardian
        // that asked the kernel at this moment would answer `nil`, and the
        // record would name no worker for the next cowork to adopt.
        #expect(await guardian.recordedWorker == spawned)
        #expect(spawned.group == spawned.pid)
    }

    /// It records one now. Not for adoption — an attached run is never
    /// adopted — but so a later cowork can STOP it if it outlives its parent,
    /// which a quiet worker does.
    @Test func `an attached run records its worker so a later cowork can stop it`() async throws {
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
            workspace: nil, bound: .unbounded, mark: DispatchID(), channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            discovery: RealProcessDiscovery())
        try await guardian.start()
        _ = await guardian.settled()
        #expect(await guardian.recordedWorker != nil, """
            an attached worker recorded no identity, so a cowork that replaces this one \
            cannot find it to stop it, and it runs for as long as it stays quiet
            """)
    }

    @Test func `a detached worker that succeeds says so`() async throws {
        let (completed, _, _) = try await run(["-c", "exit 0"])
        #expect(completed.exitStatus == 0)
        #expect(!completed.terminatedBySignal)
    }

    // MARK: The generation, indistinguishable from a ring's

    @Test func `the transcript reaches a reader through the ordinary generation`()
        async throws {
        let id = DispatchID()
        let sinks = DetachedSinks.of(id, under: root, task: false)
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh",
                                   arguments: ["-c", "printf 'sealed bytes'; printf 'and errors' >&2"]),
            workspace: nil, bound: .unbounded, mark: id, channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            detached: sinks)
        try await guardian.start()
        _ = await guardian.settled()

        let captured = try #require(await guardian.captured)
        let state = OutputGeneration.seal(captured, of: id, under: root,
                                          ceiling: RetentionBudget.default.sealedBytesTotal)
        guard case let .sealed(generation) = state else {
            Issue.record("a detached run sealed nothing: \(state)")
            return
        }
        let manifest = try #require(OutputGeneration.manifest(generation, of: id, under: root))
        #expect(String(decoding: try #require(OutputGeneration.bytes(of: .standardOutput,
                                                                     in: manifest, of: id,
                                                                     under: root)),
                       as: UTF8.self) == "sealed bytes")
        #expect(String(decoding: try #require(OutputGeneration.bytes(of: .standardError,
                                                                     in: manifest, of: id,
                                                                     under: root)),
                       as: UTF8.self) == "and errors")
    }

    @Test func `the account is the worker's own byte count`() async throws {
        let id = DispatchID()
        let sinks = DetachedSinks.of(id, under: root, task: false)
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh", arguments: ["-c", "printf 12345"]),
            workspace: nil, bound: .unbounded, mark: id, channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            detached: sinks)
        try await guardian.start()
        _ = await guardian.settled()
        let captured = try #require(await guardian.captured)
        #expect(captured.standardOutput.bytesRead == 5)
        #expect(captured.standardOutput.bytesEvicted == 0)
        #expect(captured.standardOutput.ending == .eof)
        #expect(captured.standardOutput.ending.suffixIsComplete)
    }

    @Test func `a transcript larger than the bound reports what it lost`() async throws {
        let id = DispatchID()
        let sinks = DetachedSinks.of(id, under: root, task: false)
        let guardian = Guardian(
            invocation: Invocation(executable: "/bin/sh",
                                   arguments: ["-c", "printf '%0.sa' $(seq 1 100)"]),
            workspace: nil, bound: .unbounded, mark: id, channel: nil,
            control: RealProcessControl(), events: RealProcessEventSource(),
            // A bound smaller than what the worker writes, so the loss is real
            // and the account has to state it rather than report a clean tail.
            ringBytes: 40, detached: sinks)
        try await guardian.start()
        _ = await guardian.settled()
        let captured = try #require(await guardian.captured)
        #expect(captured.standardOutput.bytes.count == 40)
        #expect(captured.standardOutput.bytesRead == 100)
        #expect(captured.standardOutput.bytesEvicted == 60)
        // The TAIL, exactly as a ring keeps: a worker echoes its own prompt and
        // the failure is at the end essentially by definition.
        #expect(captured.standardOutput.bytes == Data(repeating: UInt8(ascii: "a"), count: 40))
    }

    // MARK: The bound, while the parent is alive to enforce it

    @Test func `a detached worker past its ceiling is stopped by its parent`() async throws {
        let (completed, _, _) = try await run(["-c", "sleep 30"],
                                              within: ExecutionBound(total: .milliseconds(300)))
        #expect(completed.reachedDeadline)
        #expect(completed.terminatedBySignal)
    }
}
