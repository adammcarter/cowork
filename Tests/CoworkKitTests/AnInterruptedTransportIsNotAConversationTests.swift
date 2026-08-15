@testable import CoworkKit
import Foundation
import Testing

/// A dispatch cowork itself interrupted cannot be followed up.
///
/// **ADR 018 clause 3, verbatim:** *"`follow_up` is not a lifecycle transition.
/// It starts a new dispatch with a new ID and a protocol continuation handle
/// from a `succeeded` or `failed` predecessor. **Cancelled and timed-out
/// dispatches are ineligible because cowork forcibly interrupted their
/// transport.**"*
///
/// The gate checked two things and not this one:
///
/// ```
///   guard record.state.isTerminal      cancelled and timed_out ARE terminal
///   guard record.state != .blocked     and neither is blocked
/// ```
///
/// So both walked straight through, and the handle a killed worker happened to
/// have written was applied to a wire cowork had cut. That is the difference
/// between a conversation that ENDED and one cowork STOPPED MID-SENTENCE: the
/// first left a protocol state both ends agree on, the second left one only the
/// worker ever saw.
///
/// Found by the 15 August clause audit of the six records the previous pass had
/// run out of room for — and one of only two violations in that batch where the
/// CODE was the thing that had to move rather than the record.
@Suite
struct AnInterruptedTransportIsNotAConversationTests {
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()
    private let records = DispatchRecordsSpy()
    private let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    /// A backend that can carry a conversation, so nothing here is refused for
    /// the duller reason that there was never a handle to give.
    private static let continuing = Descriptor(
        executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
        continuationField: "session_id", resumeArguments: ["--resume", "{resume}"])

    /// The same row under a ceiling short enough to reach during a test. The
    /// timeout has to be REAL — imposed by the registry enforcing a bound —
    /// rather than a state written by hand, or the test proves nothing about
    /// the ending cowork actually produces.
    private static let brisk = Descriptor(
        executable: "/bin/cat", arguments: [], taskDelivery: .stdinRaw,
        bound: ExecutionBound(total: .milliseconds(50), grace: .milliseconds(10)),
        continuationField: "session_id", resumeArguments: ["--resume", "{resume}"])

    private func dispatcher(_ descriptor: Descriptor = continuing) -> Dispatcher {
        Dispatcher(configuration: Configuration(backends: ["helper": descriptor]),
                   registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    /// A dispatch that has written its handle and is still live.
    private func started(_ dispatcher: Dispatcher) async throws -> DispatchID {
        let id = try await dispatcher.dispatch(task: "first", backend: "helper",
                                               workspace: .unconfined)
        let standardOutput = try #require(events.armedDescriptors.first)
        events.offer(Data(#"{"session_id":"H-INTERRUPTED"}"#.utf8), on: standardOutput)
        return id
    }

    // MARK: The two endings cowork imposes

    @Test func `a cancelled predecessor is refused, not resumed`() async throws {
        let dispatcher = dispatcher()
        let parent = try await started(dispatcher)
        _ = await registry.cancel(parent)
        events.release()
        _ = await registry.wait(parent, for: .seconds(5))
        #expect(try await registry.record(parent)?.state == .cancelled,
                "the predecessor really was cancelled, or this proves nothing")

        let spawnsBefore = control.spawns.count

        await #expect(throws: Dispatcher.Failure.refused(
            .predecessorInterrupted(parent.value, state: "cancelled")
        )) {
            try await dispatcher.followUp(parent.value, task: "continue")
        }

        #expect(control.spawns.count == spawnsBefore,
                "a refused follow-up must not launch anything")
    }

    @Test func `a timed-out predecessor is refused too`() async throws {
        // The same rule, the other ending cowork imposes — and reached by
        // letting a real ceiling expire rather than by writing the state down.
        // Kept separate from the cancellation rather than parameterised: the
        // two arrive by different routes, one a caller's decision and one a
        // ceiling's, and a single case would hide it if only one were gated.
        let dispatcher = dispatcher(Self.brisk)
        let parent = try await started(dispatcher)
        _ = await registry.wait(parent, for: .seconds(5))
        #expect(try await registry.record(parent)?.state == .timedOut,
                "the ceiling really expired, or this proves nothing")

        await #expect(throws: Dispatcher.Failure.refused(
            .predecessorInterrupted(parent.value, state: "timed_out")
        )) {
            try await dispatcher.followUp(parent.value, task: "continue")
        }
    }

    // MARK: The ending the worker reached on its own

    @Test func `a predecessor that ended on its own account is still followed up`() async throws {
        // The positive control, and it is not optional: without it the gate
        // above could be satisfied by refusing EVERY follow-up, which would
        // pass both tests and break the feature outright.
        let dispatcher = dispatcher()
        let parent = try await started(dispatcher)
        control.markExited(control.lastSpawned, status: 0)
        events.release()
        _ = await registry.wait(parent, for: .seconds(5))
        #expect(try await registry.record(parent)?.state == .succeeded)

        let child = try await dispatcher.followUp(parent.value, task: "continue")
        #expect(child != parent, "a follow-up is a NEW dispatch with its own identifier")
    }

    @Test func `a failure is an ending, not an interruption`() async throws {
        // ADR 018 clause 3 names `failed` as eligible beside `succeeded`, and
        // the reason is the distinction this whole suite is about: a worker
        // that failed reached its own ending and left a protocol state both
        // ends agree on. Cowork cut nothing.
        let dispatcher = dispatcher()
        let parent = try await started(dispatcher)
        control.markExited(control.lastSpawned, status: 1)
        events.release()
        _ = await registry.wait(parent, for: .seconds(5))
        #expect(try await registry.record(parent)?.state == .failed)

        let child = try await dispatcher.followUp(parent.value, task: "continue")
        #expect(child != parent, "a failed worker is still a conversation to carry on from")
    }
}
