@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// An ending that lands while the launch is still in flight.
///
/// There is a window between the spawn returning and the registry being handed
/// the guardian that can stop what it produced. A worker exists throughout it,
/// and the registry cannot see one — so an ending claimed here finds no
/// guardian, and everything downstream of that reads as if nothing had been
/// running: `containment: unchecked` about a process that demonstrably existed,
/// no transcript, and a reap failure — the one result that means something may
/// have SURVIVED — downgraded to "nobody looked".
///
/// `LaunchHandshakeTests` covers the same window's claims. This covers what the
/// claims then produce, which is the part a caller acts on.
//: @use-case:dispatch.containment.an_ending_landing_in_the_launch_window_still_contains_the_worker
@Suite
struct LaunchWindowTests {
    private let root: URL
    /// Where a fixture's own files live. Deliberately NOT the records root: a
    /// store is entitled to walk what is under it, and a worker script sitting
    /// there is a stray directory entry pretending to be a dispatch.
    private let bench: URL

    init() throws {
        let stem = "window-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory.appendingPathComponent(stem)
        bench = FileManager.default.temporaryDirectory.appendingPathComponent("\(stem)-bench")
    }

    /// A control that runs a hook after the spawn has really happened and
    /// before it reports back — which is the window, held open.
    ///
    /// The dispatch's identity comes out of the child's own environment rather
    /// than being passed in, because the caller does not have it yet: the call
    /// that returns it is the one being suspended.
    private final class HoldingTheWindowOpen: ProcessControl, @unchecked Sendable {
        private let real = RealProcessControl()
        private let inTheWindow: @Sendable (DispatchID) -> Void
        private(set) var spawned: pid_t = 0

        init(_ inTheWindow: @escaping @Sendable (DispatchID) -> Void) {
            self.inTheWindow = inTheWindow
        }

        func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
                   environment: [String: String],
                   stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
            let pid = try real.spawn(invocation, in: workspace,
                                     environment: environment, stdio: stdio)
            spawned = pid
            if let mark = environment["COWORK_DISPATCH_ID"] {
                inTheWindow(DispatchID(value: mark))
            }
            return pid
        }

        func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t? {
            try real.statusWithoutReaping(pid, blocking: blocking)
        }
        func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32 { real.signalGroup(group, signal) }
        func groupIsGone(_ group: pid_t) -> Bool { real.groupIsGone(group) }
        func reap(_ pid: pid_t) throws -> Int32 { try real.reap(pid) }
    }

    /// A registry the hook can reach, which the hook itself is built before.
    private final class Holder: @unchecked Sendable {
        var registry: Registry?
    }

    /// A worker that says something and then stays up, so there is both a
    /// transcript to lose and a process to leave behind.
    private func dispatcher(_ control: some ProcessControl,
                            _ registry: Registry) -> Dispatcher {
        let backend = Descriptor(executable: "/bin/sh",
                                 arguments: ["-c", "echo begun; sleep 60"],
                                 taskDelivery: .argv)
        return dispatcher(control, registry, running: backend)
    }

    private func dispatcher(_ control: some ProcessControl, _ registry: Registry,
                            running backend: Descriptor) -> Dispatcher {
        Dispatcher(configuration: Configuration(backends: ["slow": backend]),
                   registry: registry,
                   control: control,
                   events: { RealProcessEventSource() },
                   workspaces: FileSystemWorkspaces())
    }

    /// A worker that speaks on both channels and then stays up — and, when
    /// asked, leaves a descendant holding exactly ONE of them open after it is
    /// gone.
    ///
    /// Three things make the descendant a genuine half of a pair, and every one
    /// of them was measured rather than reasoned about.
    ///
    /// `set -m` gives the background job its own process group, so it outlives
    /// the group kill that stops the worker. `set +m` immediately AFTER it is
    /// what keeps that from taking the rest of the script with it: with job
    /// control still on, the worker's own trailing `sleep` gets a group of its
    /// own too, escapes the kill holding BOTH channels, and neither of them ends
    /// — a run that then reports `no` for a reason that has nothing to do with
    /// the rule under test. And `2>/dev/null` gives the descendant its own
    /// stderr, so it inherits stdout and nothing else.
    ///
    /// And it waits by `exec`-ing, which is the third measured thing. A shell
    /// that stays up around a background `sleep` leaves TWO processes in the
    /// killed group, and the reap that harvest follows waits only for the
    /// LEADER: under load the leader was reaped while its child was still
    /// dying, so at the moment of harvest that child held both channels and
    /// NEITHER had ended. `exec` leaves exactly one process in the group, so
    /// the reap that harvest follows is the close of the last copy of stderr
    /// this run has, rather than probably being.
    ///
    /// The readiness file is written LAST, so the ending is claimed at a point
    /// where the descendant demonstrably exists rather than a few microseconds
    /// before the shell got round to forking it.
    private func worker(holdingStdoutAfterwards holding: Bool,
                        recording descendant: String,
                        announcing ready: String) throws -> Descriptor {
        try FileManager.default.createDirectory(at: bench, withIntermediateDirectories: true)
        let leaving = """
        set -m
        sleep 120 2>/dev/null &
        set +m
        printf '%s\\n' "$!" > '\(descendant)'
        """
        let script = bench.appendingPathComponent("worker-\(holding).sh")
        try """
        \(holding ? leaving : "")
        printf 'begun\\n'
        printf 'begun\\n' >&2
        printf 'ready\\n' > '\(ready)'
        exec sleep 120
        """.write(to: script, atomically: true, encoding: .utf8)
        return Descriptor(executable: "/bin/sh", arguments: [script.path, "{task}"],
                          taskDelivery: .argv)
    }

    /// Every process number a worker wrote down.
    private func recorded(in path: String) -> [pid_t] {
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        return text.split(separator: "\n")
            .compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
    }

    @Test func `a cancel in the launch window still reports what was contained`() async throws {
        // What is asserted is `sawEOF`, and it took a wrong first draft to see
        // why. `containment` cannot carry this: its vocabulary has no `clean`,
        // because nothing in this build verifies one, so a kill that worked and
        // a dispatch nobody looked at both write `unchecked`. `sawEOF` is the
        // field that separates them — `yes` or `no` means cowork watched this
        // worker's streams to the end, `unknown` means there was nothing there
        // to watch. The value of the fix is still real: `fault`, the one result
        // that means something may have SURVIVED, can now reach the record,
        // where before this it was discarded with the guardian.
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-window"))
        let held = Holder()
        held.registry = registry
        let control = HoldingTheWindowOpen { id in
            let done = DispatchSemaphore(value: 0)
            Task { [registry = held.registry] in
                _ = await registry?.cancel(id)
                done.signal()
            }
            done.wait()
        }

        let id = try await dispatcher(control, registry).dispatch(
            task: "go", backend: "slow", workspace: .unconfined)
        let record = await registry.wait(id, for: .seconds(15))

        #expect(record?.state == .cancelled)
        #expect(record?.sawEOF != .unknown,
                "a worker existed and cowork watched it stop; that is not nothing")
        #expect(record?.output != nil,
                "and what it managed to say before it was stopped is not thrown away")
    }

    @Test func `a shutdown in the launch window leaves no worker behind`() async throws {
        // The orphan this whole milestone exists to prevent, in the one window
        // the drain cannot see into. A dispatch past authorisation and not yet
        // attached is live, guardian-less, and stopped by nobody — so cowork
        // exits reporting a clean drain while its worker runs on.
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-window"))
        let held = Holder()
        held.registry = registry
        let control = HoldingTheWindowOpen { _ in
            let done = DispatchSemaphore(value: 0)
            Task { [registry = held.registry] in
                await registry?.shutdown()
                done.signal()
            }
            done.wait()
        }

        let id = try await dispatcher(control, registry).dispatch(
            task: "go", backend: "slow", workspace: .unconfined)
        let record = await registry.wait(id, for: .seconds(15))

        #expect(record?.state.isTerminal == true,
                "a dispatch the drain walked past is one nothing will ever end")
        // The process itself, because a terminal record proves only what cowork
        // wrote down. `ESRCH` is the only answer that means gone.
        #expect(kill(control.spawned, 0) != 0 && errno == ESRCH,
                "its worker outlived the shutdown that was supposed to stop it")
    }

    @Test(arguments: [
        // Both channels ended, so the evidence may say so.
        (why: "a worker that took both of its channels with it", holding: false,
         expected: SawEOF.yes),
        // ONE channel ended. A descendant that escaped the group kill still
        // holds stdout, so nobody ever saw that channel end — and `yes` here
        // would be cowork vouching for a transcript it has no end for.
        (why: "a worker whose descendant still holds stdout", holding: true,
         expected: SawEOF.no),
    ])
    func `the evidence says both channels ended only when both of them did`(
        why: String, holding: Bool, expected: SawEOF
    ) async throws {
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
        // `sawEOF` is the field the test above leans on to show that evidence
        // reached the record at all, and PRESENT is not the same as TRUE. Both
        // `yes` and `no` are present, and only one of them is right about a run
        // where a descendant outlived the worker holding a channel open — so
        // this pins the value rather than its presence. An ending claimed in the
        // launch window still has to report what stopping the worker produced;
        // reporting it wrongly is the same defect wearing a better word.
        let descendants = bench.appendingPathComponent("descendants-\(holding)").path
        let ready = bench.appendingPathComponent("ready-\(holding)").path
        let backend = try worker(holdingStdoutAfterwards: holding,
                                 recording: descendants, announcing: ready)

        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-window"))
        let held = Holder()
        held.registry = registry
        // The claim lands in the window, exactly as it does above — but only
        // once the worker has finished arranging what this run is about. The
        // hook runs inside `spawn`, before the guardian exists, so waiting here
        // cannot race the kill.
        let arrived = ArrivedInTheWindow()
        let control = HoldingTheWindowOpen { id in
            arrived.ready = fileAppeared(ready, within: 15)
            let done = DispatchSemaphore(value: 0)
            Task { [registry = held.registry] in
                _ = await registry?.cancel(id)
                done.signal()
            }
            done.wait()
        }

        let id = try await dispatcher(control, registry, running: backend).dispatch(
            task: "go", backend: "slow", workspace: .unconfined)
        let record = await registry.wait(id, for: .seconds(20))
        let survivors = recorded(in: descendants)
        defer { for pid in survivors where kill(pid, 0) == 0 { kill(pid, SIGKILL) } }

        #expect(arrived.ready, "\(why): the worker never got going, so this ran on nothing")
        #expect(record?.state == .cancelled, "\(why): something other than the cancel ended it")
        // THE FIXTURE, CHECKED RATHER THAN ASSUMED. Both drafts before this one
        // were green under the mutation because NEITHER channel had ended, and
        // a run where neither ends reports `no` for a reason that has nothing to
        // do with the rule. Two channels that DISAGREE is the entire premise, so
        // what makes them disagree is asserted: the worker is gone, and with it
        // the only copy of stderr this run had, while the descendant that holds
        // stdout is demonstrably still there.
        #expect(kill(control.spawned, 0) != 0 && errno == ESRCH,
                "\(why): the worker itself is still there, so its stderr has not ended")
        #expect(survivors.count == (holding ? 1 : 0),
                "\(why): expected \(holding ? 1 : 0) descendant, got \(survivors)")
        #expect(survivors.allSatisfy { kill($0, 0) == 0 },
                "\(why): the descendant had already gone, so nothing was holding stdout open")

        #expect(record?.sawEOF == expected, """
        \(why): the record says `\(record?.sawEOF.rawValue ?? "nothing")` and both channels \
        \(expected == .yes ? "did" : "did not") end. `yes` is a claim about BOTH of them — a \
        run cowork watched to the end on one channel and stopped listening to on the other is \
        one it cannot vouch for, and saying it can is the transcript-ended untruth this field \
        exists to prevent.
        """)
        #expect(!FileManager.default.fileExists(atPath: "/tmp/cowork-must-not-exist"))
    }
}

/// Whether the hook that holds the window open found the world it needed.
///
/// A class because the hook runs on the spawning thread: a test that read a
/// plain `var` here would be reading it across the thread that wrote it.
private final class ArrivedInTheWindow: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var ready: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Hold until a file the worker writes is there, bounded.
///
/// A free function so the hook that waits on it carries nothing across a thread
/// boundary but a path.
private func fileAppeared(_ path: String, within seconds: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if FileManager.default.fileExists(atPath: path) { return true }
        usleep(2000)
    }
    return false
}
//: @use-case:end dispatch.containment.an_ending_landing_in_the_launch_window_still_contains_the_worker
