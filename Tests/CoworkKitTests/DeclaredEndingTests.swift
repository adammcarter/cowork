@testable import CoworkKit
import Foundation
import Testing

/// A worker's own account of why it stopped, all the way to the record.
///
/// `WorkerDeclarationTests` proves the channel and `VerdictTests` proves the
/// rule, and both passed throughout a change that quietly severed the wire
/// between them: the guardian offered the channel to the child and nobody ever
/// read it back, so `needs_input` and `blocked` became unreachable end to end
/// while every unit test stayed green.
///
/// That is the shape of gap a unit test cannot see, so this suite runs a real
/// worker and reads the real record.
//: @use-case:dispatch.lifecycle.a_worker_says_why_it_stopped_early
@Suite
struct DeclaredEndingTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("declared-\(UUID().uuidString)")
    }

    /// A worker that writes the given declaration to the channel it was handed,
    /// then exits cleanly — so nothing but the declaration could produce the
    /// ending under test.
    private func dispatchDeclaring(_ json: String) async throws -> DispatchRecord? {
        let records = try FileSystemDispatchRecords(root: root)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-declared"))
        let backend = Descriptor(
            executable: "/bin/sh",
            arguments: ["-c", "printf '%s' '\(json)' | sed \"s/TOKEN/$COWORK_DECLARE_TOKEN/\" "
                + "> \"$COWORK_DECLARE_PATH\"; exit 0"],
            taskDelivery: .argv)
        let dispatcher = Dispatcher(configuration: Configuration(backends: ["declarer": backend]),
                                    registry: registry,
                                    control: RealProcessControl(),
                                    events: { RealProcessEventSource() },
                                    workspaces: FileSystemWorkspaces())

        let id = try await dispatcher.dispatch(task: "go", backend: "declarer",
                                               workspace: .unconfined)
        return await registry.wait(id, for: .seconds(10))
    }

    @Test func `a worker that asks a question ends needs_input`() async throws {
        // Exit zero, so nothing but the declaration can produce this ending —
        // an implementation that ignores the channel reports `succeeded`.
        let record = try await dispatchDeclaring(
            #"{"stop":"needs_input","reason":"two schemas fit","question":"which one?","token":"TOKEN"}"#)

        #expect(record?.state == .needsInput)
        #expect(record?.verdict?.strength == .declared,
                "and it is worth more than an exit code, which is the point of asking")
        #expect(record?.verdict?.diagnostics.contains("question=which one?") == true)
    }

    @Test func `a worker that lacks a grant ends blocked`() async throws {
        let record = try await dispatchDeclaring(
            #"{"stop":"blocked","reason":"no credential for the registry","token":"TOKEN"}"#)

        #expect(record?.state == .blocked)
        #expect(record?.verdict?.strength == .declared)
    }

    @Test func `a declaration sealed with the wrong secret is refused, not adopted`() async throws {
        // The containment, end to end. A sibling dispatch writing here must not
        // be able to decide this dispatch's ending — and the refusal must still
        // be reported, because a contested channel is a fact about the run.
        let record = try await dispatchDeclaring(
            #"{"stop":"blocked","reason":"I speak for another dispatch","token":"guessed"}"#)

        #expect(record?.state == .succeeded, "the exit code decided it, as if nothing was said")
        #expect(record?.verdict?.diagnostics.contains("declare.wrong-token") == true,
                "but the attempt is on the record rather than erased")
    }

    @Test func `a worker that declares nothing is still judged by its exit`() async throws {
        // The rule that keeps the others honest: cowork does not go looking for
        // a reason to use a richer word.
        let records = try FileSystemDispatchRecords(root: root)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-quiet"))
        let backend = Descriptor(executable: "/bin/sh", arguments: ["-c", "exit 3"],
                                 taskDelivery: .argv)
        let dispatcher = Dispatcher(configuration: Configuration(backends: ["quiet": backend]),
                                    registry: registry,
                                    control: RealProcessControl(),
                                    events: { RealProcessEventSource() },
                                    workspaces: FileSystemWorkspaces())

        let id = try await dispatcher.dispatch(task: "go", backend: "quiet", workspace: .unconfined)
        let record = await registry.wait(id, for: .seconds(10))

        #expect(record?.state == .failed)
        #expect(record?.verdict?.strength == .exitCodeOnly)
    }
}
//: @use-case:end dispatch.lifecycle.a_worker_says_why_it_stopped_early
