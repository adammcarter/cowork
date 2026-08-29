@testable import CoworkKit
import Foundation
import Testing

/// The seams that make the races testable at all.
///
/// Everything dangerous about containment is an ORDERING: kill the group while
/// the leader is still un-reaped, or a later signal lands on whatever process
/// inherited the number. Against raw syscalls that is unassertable — you would
/// be waiting on the kernel to recycle a pid — so both the syscalls and the
/// notification delivery go behind a seam a test can drive.
///
/// These are contract tests for the fakes themselves, and deliberately nothing
/// more. There is no guardian yet, so a defence test here could only assert
/// that no signal followed a reap — which an implementation that never signals
/// at all would also satisfy. That test belongs where a real guardian can be
/// held to the whole positive sequence.
@Suite
struct ProcessSeamTests {

    @Test func `NODEV represents an absent controlling terminal`() {
        var resolverWasCalled = false

        let terminal = RealDispatchOriginProcessTable.terminalName(for: UInt32.max) { _ in
            resolverWasCalled = true
            return "ttys001"
        }

        #expect(terminal == nil)
        #expect(!resolverWasCalled,
                "NODEV is the kernel's no-terminal value; it must not be sent to devname_r")
    }

    @Test func `kernel pid fields preserve their raw bit pattern`() {
        let raw = UInt32(0x8000_0001)

        #expect(RealDispatchOriginProcessTable.processID(for: raw) == pid_t(bitPattern: raw))
    }

    // MARK: What the recorder can prove about order

    @Test func `records what was called and in which order`() throws {
        // The claim these fakes exist to make assertable is "no group was
        // signalled after the leader was reaped". That is a statement about
        // sequence, so sequence is what gets captured — not a set, and not a
        // count.
        let control = RecordingProcessControl()

        _ = try control.spawn(Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
                              in: nil, environment: [:], stdio: control.pipes())
        _ = try control.statusWithoutReaping(control.lastSpawned, blocking: false)
        _ = control.signalGroup(control.lastSpawned, SIGTERM)
        _ = try control.reap(control.lastSpawned)

        #expect(control.calls == [.spawn, .statusWithoutReaping, .signalGroup(SIGTERM), .reap])
    }

    @Test func `notices a signal sent after the identifier was freed`() throws {
        // The wrong ORDER, so the fake can be trusted to catch it later. Reaping
        // frees the number; a group signal afterwards can only land on whoever
        // was given it next.
        let control = RecordingProcessControl()
        _ = try control.spawn(Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
                              in: nil, environment: [:], stdio: control.pipes())
        _ = try control.reap(control.lastSpawned)
        _ = control.signalGroup(control.lastSpawned, SIGKILL)

        #expect(control.signalledAfterReaping,
                "a fake that could not see this could not defend the invariant")
    }

    @Test func `a correct order does not read as a violation`() throws {
        // The other half, and the one that stops the check being vacuous: a fake
        // that answered `true` unconditionally would pass the test above and
        // prove nothing at all.
        let control = RecordingProcessControl()
        _ = try control.spawn(Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
                              in: nil, environment: [:], stdio: control.pipes())
        _ = control.signalGroup(control.lastSpawned, SIGKILL)
        _ = try control.reap(control.lastSpawned)

        #expect(!control.signalledAfterReaping)
    }

    // MARK: Forcing what the kernel will not do on demand

    @Test func `an identifier can be handed to an unrelated group on demand`() throws {
        // Waiting for a real pid to be recycled is not a test. The fake grants
        // the number to a stranger the moment it is reaped, so the window the
        // un-reaped-zombie defence exists to close can be entered deliberately.
        let control = RecordingProcessControl()
        _ = try control.spawn(Invocation(executable: "/bin/sh", arguments: ["-c", "exit 0"]),
                              in: nil, environment: [:], stdio: control.pipes())
        let ours = control.lastSpawned
        control.willReuseIdentifierAfterReaping()

        #expect(control.groupOwner(of: ours) == .ours)
        _ = try control.reap(ours)
        #expect(control.groupOwner(of: ours) == .aStranger,
                "the same number, now somebody else's — which is the whole hazard")
    }

    // MARK: Notification delivery, held and released

    // Not `async`: the wait below is a blocking semaphore, which Swift 6 marks
    // `noasync` precisely so it cannot be parked on a cooperative thread. A
    // blocking wait belongs on a blocking test.
    @Test func `an exit notice can be withheld and then released`() throws {
        // Deadline-versus-exit is decided by which EVENT happened first, not by
        // which continuation the scheduler resumed. Testing that needs the exit
        // notice held while the clock passes — impossible against a real
        // DispatchSource, which is why delivery is its own seam.
        let events = RecordingProcessEventSource()
        let notified = DispatchSemaphore(value: 0)
        events.onExit(of: 4242) { notified.signal() }

        events.withhold()
        #expect(notified.wait(timeout: .now() + .milliseconds(200)) == .timedOut,
                "withheld means withheld; otherwise the race cannot be staged")

        events.release()
        #expect(notified.wait(timeout: .now() + .seconds(2)) == .success)
    }

    @Test func `bytes arrive in the order they were offered`() throws {
        // A transcript assembled out of order would be a different answer from
        // the one the worker gave.
        let events = RecordingProcessEventSource()
        var read: [String] = []
        events.onReadable(descriptor: 1) { read.append(String(decoding: $0, as: UTF8.self)) }

        events.offer(Data("first".utf8), on: 1)
        events.offer(Data("second".utf8), on: 1)

        #expect(read == ["first", "second"])
    }
}
