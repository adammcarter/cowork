@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// The spawn seam for a worker that must outlive the process that started it.
///
/// **What actually keeps it alive is the STDIO, and that is a measured fact
/// rather than a design intention.** Three separations were driven against the
/// real syscalls on 2026-09-03:
///
/// ```
///   pipes + own group + sigdef      the worker DIES with the parent — SIGPIPE
///                                   at its next write, once the parent's read
///                                   ends have gone with it
///   files + own group               the worker SURVIVES
///   files + own session (setsid)    the worker SURVIVES
/// ```
///
/// So the mutation that proves survival is the SINK — put the pipes back and a
/// detached worker dies with its parent. `setsid` buys a different property
/// this suite states separately and the survival test does not measure: no
/// controlling terminal, so a `^C` delivered to the starting session's
/// foreground group never reaches the worker.
///
/// The exit status is the other half. Nobody waits on a process that is not
/// their child, so `wait(2)` cannot tell a later cowork how a detached worker
/// ended — the number is destroyed with the process. The wrapper writes it into
/// the records store instead, by rename so a reader never sees half of it.
@Suite
struct ADetachedWorkerIsSeparatedFromTheParentAtTheSpawnTests {
    /// Everything this suite writes, and the only place it may write.
    private let stage: URL
    private let control = RealProcessControl()

    init() throws {
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("detached-spawn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    }

    private func sinks(_ name: String, input: URL? = nil) -> DetachedSinks {
        DetachedSinks(input: input,
                      output: stage.appendingPathComponent("\(name).out"),
                      errors: stage.appendingPathComponent("\(name).err"),
                      exit: stage.appendingPathComponent("\(name).exit"))
    }

    /// Wait for the worker to be over, up to a bound, then reap it.
    ///
    /// **By identity and never by `kill(pid, 0)`**, which is the codebase's own
    /// liveness contract and the reason this helper exists: a detached worker is
    /// STILL THIS PROCESS'S CHILD while this process is alive — `setsid` changes
    /// the session and not the parentage — so the moment it exits it becomes an
    /// un-reaped zombie, and a signal-zero probe reports a corpse as alive.
    /// `proc_pidinfo` fails for a zombie, which is exactly the distinction
    /// wanted.
    ///
    /// The reap afterwards is this suite's own tidiness: a test process that
    /// left eleven zombies behind would be leaking the very identifiers the
    /// reuse guard is about.
    private func waitForExit(_ pid: pid_t, within seconds: Double = 10) -> Bool {
        let discovery = RealProcessDiscovery()
        let deadline = Date().addingTimeInterval(seconds)
        var gone = false
        while Date() < deadline {
            if discovery.identity(of: pid) == nil { gone = true; break }
            usleep(20_000)
        }
        _ = try? control.reap(pid)
        return gone
    }

    private func text(_ file: URL) -> String {
        (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    // MARK: The separation

    @Test func `a detached worker leads its own session`() throws {
        let places = sinks("session")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 0.2"]),
            in: nil, environment: [:], sinks: places)
        // Its own session AND therefore its own group, which is what keeps
        // `killpg` working for cancel exactly as it does for an attached one.
        #expect(getsid(pid) == pid)
        #expect(getpgid(pid) == pid)
        // And not this process's session, which is the separation being made.
        #expect(getsid(pid) != getsid(0))
        #expect(waitForExit(pid))
    }

    @Test func `a detached worker's channels are files and not pipes`() throws {
        let places = sinks("channels")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh",
                       arguments: ["-c", "printf out; printf err >&2"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        #expect(text(places.output) == "out")
        #expect(text(places.errors) == "err")
    }

    @Test func `a detached worker with no task reads end of file on stdin`() throws {
        let places = sinks("emptystdin")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "wc -c"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        // `/dev/null` and never an inherited descriptor: a worker that slurps
        // its own stdin must reach EOF rather than wait for a write that is
        // never coming from a parent that may already be gone.
        #expect(text(places.output).trimmingCharacters(in: .whitespacesAndNewlines) == "0")
    }

    @Test func `a detached worker is handed its task as a file`() throws {
        let task = stage.appendingPathComponent("task")
        try "the brief".write(to: task, atomically: true, encoding: .utf8)
        let places = sinks("task", input: task)
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "cat"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        #expect(text(places.output) == "the brief")
    }

    @Test func `a detached worker inherits no descriptor of the parent's`() throws {
        // A pipe this process holds both ends of. With `CLOEXEC_DEFAULT` the
        // child never sees it; without, the child's write end would keep it
        // from ever reaching end-of-file here.
        let held = Pipe()
        let places = sinks("descriptors")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "sleep 0.1"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        try? held.fileHandleForWriting.close()
        // EOF arrives because nothing else in the world holds the write end.
        #expect(held.fileHandleForReading.availableData.isEmpty)
        try? held.fileHandleForReading.close()
    }

    // MARK: The exit status nobody could have waited for

    @Test func `a detached worker writes down how it ended`() throws {
        let places = sinks("code")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "exit 7"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        #expect(DetachedEnding.read(from: places.exit) == .exited(code: 7))
    }

    @Test func `a detached worker that was killed says which signal`() throws {
        let places = sinks("signal")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "kill -9 $$"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        #expect(DetachedEnding.read(from: places.exit) == .killed(by: SIGKILL))
    }

    @Test func `an ending nobody wrote down is never read as a success`() throws {
        // The file a worker still running has not written yet, and the file a
        // worker cowork killed before its wrapper could finish never will. Both
        // are the same fact — nobody can say — and neither may come back as a
        // clean exit.
        #expect(DetachedEnding.read(from: stage.appendingPathComponent("never")) == nil)
        let half = stage.appendingPathComponent("half")
        try "not a number".write(to: half, atomically: true, encoding: .utf8)
        #expect(DetachedEnding.read(from: half) == nil)
    }

    @Test func `the ending is published whole or not at all`() throws {
        let places = sinks("atomic")
        let pid = try control.spawnDetached(
            Invocation(executable: "/bin/sh", arguments: ["-c", "exit 3"]),
            in: nil, environment: [:], sinks: places)
        #expect(waitForExit(pid))
        // The partial the wrapper renames from must never be left behind under
        // the name a reader looks for, and never beside it either: a reader
        // that found one would be reading a file still being written.
        let partial = URL(fileURLWithPath: places.exit.path + ".partial")
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(DetachedEnding.read(from: places.exit) == .exited(code: 3))
    }

    // MARK: The guards the attached seam already keeps

    @Test func `a non absolute process image is refused before the spawn`() throws {
        // LAYER TWO, unchanged by detachment: the wrapper's own image is
        // absolute, so a build that checked the SPAWNED image rather than the
        // row's would let a relative one through under `/bin/sh`.
        #expect(throws: SpawnFailure.self) {
            try control.spawnDetached(Invocation(executable: "claude", arguments: []),
                                      in: nil, environment: [:], sinks: sinks("relative"))
        }
    }

    @Test func `an executable that changed since admission is refused`() throws {
        let planted = stage.appendingPathComponent("tool")
        try "#!/bin/sh\nexit 0\n".write(to: planted, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: planted.path)
        let admitted = LaunchPreflight.of(planted.path).identity
        try "#!/bin/sh\nexit 1\n".write(to: planted, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: planted.path)
        #expect(throws: SpawnFailure.self) {
            try control.spawnDetached(
                Invocation(executable: planted.path, executableIdentity: admitted,
                           arguments: []),
                in: nil, environment: [:], sinks: sinks("changed"))
        }
    }
}
