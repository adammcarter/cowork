@testable import CoworkKit
import Foundation
import Testing

/// A dispatch cowork itself stopped can still be followed up.
///
/// ADR 018 clause 3 refused a cancelled or timed-out predecessor from 15 August
/// to 4 September, on the reasoning that cowork had cut its transport
/// mid-sentence, so a handle it wrote named a conversation the other end never
/// finished. The owner's reading, and the amendment: the worker keeps its own
/// side of the conversation across an interruption — a cancelled turn is
/// exactly when "carry on from where you were" is wanted — and what the caller
/// is owed is to be TOLD the predecessor was stopped, which the tool's answer
/// now says. The two endings the worker reached on its own are unchanged.
@Suite
struct AStoppedPredecessorIsStillAConversationTests {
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

    @Test func `a cancelled predecessor is followed up`() async throws {
        let dispatcher = dispatcher()
        let parent = try await started(dispatcher)
        _ = await registry.cancel(parent)
        events.release()
        _ = await registry.wait(parent, for: .seconds(5))
        #expect(try await registry.record(parent)?.state == .cancelled,
                "the predecessor really was cancelled, or this proves nothing")

        let spawnsBefore = control.spawns.count
        let child = try await dispatcher.followUp(parent.value, task: "continue")
        #expect(child != parent, "a follow-up is a NEW dispatch with its own identifier")
        #expect(control.spawns.count == spawnsBefore + 1, "the follow-up launched nothing")
    }

    @Test func `a timed-out predecessor is followed up too`() async throws {
        // The other ending cowork imposes, reached by letting a real ceiling
        // expire rather than by writing the state down.
        let dispatcher = dispatcher(Self.brisk)
        let parent = try await started(dispatcher)
        _ = await registry.wait(parent, for: .seconds(5))
        #expect(try await registry.record(parent)?.state == .timedOut,
                "the ceiling really expired, or this proves nothing")

        let child = try await dispatcher.followUp(parent.value, task: "continue")
        #expect(child != parent)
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
