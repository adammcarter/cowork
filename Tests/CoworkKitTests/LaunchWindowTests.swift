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
//: @use-case:dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles
@Suite
struct LaunchWindowTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("window-\(UUID().uuidString)")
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
        return Dispatcher(configuration: Configuration(backends: ["slow": backend]),
                          registry: registry,
                          control: control,
                          events: { RealProcessEventSource() },
                          workspaces: FileSystemWorkspaces())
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
}
//: @use-case:end dispatch.containment.a_worker_does_not_outlive_the_dispatch_or_reach_past_its_own_handles
