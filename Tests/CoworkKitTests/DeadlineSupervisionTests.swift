@testable import CoworkKit
import Foundation
import Testing

/// What cowork is still watching, and for how long.
///
/// A dispatch whose row declares a ceiling is given a supervisor that sleeps
/// until it and then asks whether the worker is still going. For a worker that
/// runs the whole way that is exactly right. For the ordinary case — a worker
/// that finishes in seconds — it is a long sleep holding a guardian for work
/// that is over, one per dispatch, for as long as the process lives. The answer
/// it eventually gives is correct; it is the waiting that accumulates.
///
/// A row that declares NO ceiling starts no supervisor at all, which is a
/// different question and lives in `ATimeCeilingIsOptInTests`.
///
/// This is about a resident server rather than a test run. Nothing here fails
/// visibly: the record is right, the worker is gone, and the only symptom is a
/// process that grows all day.
//: @use-case:dispatch.lifecycle.a_ceiling_with_nothing_left_to_enforce_is_called_off
@Suite
struct DeadlineSupervisionTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ceiling-\(UUID().uuidString)")
    }

    private func dispatcher(_ registry: Registry, running command: String) -> Dispatcher {
        // An hour, DECLARED — there is no default to inherit any more, and a
        // declared ceiling is what this suite is about. Long on purpose:
        // nothing in this test may depend on waiting the ceiling out.
        let backend = Descriptor(executable: "/bin/sh", arguments: ["-c", command],
                                 taskDelivery: .argv,
                                 bound: ExecutionBound(total: .seconds(3600)))
        return Dispatcher(configuration: Configuration(backends: ["quick": backend]),
                          registry: registry,
                          control: RealProcessControl(),
                          events: { RealProcessEventSource() },
                          workspaces: FileSystemWorkspaces())
    }

    @Test func `a worker that finishes early stops being watched for its ceiling`() async throws {
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-ceiling"))
        let id = try await dispatcher(registry, running: "exit 0")
            .dispatch(task: "go", backend: "quick", workspace: .unconfined)

        _ = await registry.wait(id, for: .seconds(10))

        #expect(await registry.isSupervising(id) == false,
                "settled in every sense that matters, and still being waited on")
    }

    @Test func `a worker that is still going is still watched`() async throws {
        // The half that keeps the other honest. A supervisor dropped early is a
        // DECLARED ceiling nobody enforces, which is the worse of the two
        // failures — sleeping tasks cost memory, an unenforced ceiling costs a
        // user the limit they asked for.
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-ceiling"))
        let id = try await dispatcher(registry, running: "sleep 30")
            .dispatch(task: "go", backend: "quick", workspace: .unconfined)

        // Long enough for the launch to have finished, far short of the ceiling.
        try await Task.sleep(for: .milliseconds(500))

        #expect(await registry.isSupervising(id))
        await registry.shutdown()
        #expect(await registry.isSupervising(id) == false, "and the drain takes it with everything else")
    }
}
//: @use-case:end dispatch.lifecycle.a_ceiling_with_nothing_left_to_enforce_is_called_off
