//: @use-case:dispatch.model.the_model_arguments_come_first_of_the_conditional_arrays
import CoworkKit
import Foundation
import Testing

/// `model_args` goes FIRST of the conditional arrays, and the whole argv is
/// asserted rather than described.
///
/// ```
///   args                 the row's own, task substituted if delivery is argv
///   ├─ model_args        FIRST of the conditionals — the model is a property of
///   │                    WHICH WORKER RUNS, not of where it runs or what it may read
///   ├─ workspace_args    only when there is a workspace
///   ├─ resume_args       only when there is a handle
///   └─ standing_args     only when there is a carrier
/// ```
///
/// **v4 called ordering "part of the contract" and never stated it; v6 states
/// it, and the reason is the one the existing order already carries: ordering is
/// observable to a real agent, so leaving it to whoever writes the launch would
/// make two builds two products.** `model_args` is first because a harness that
/// cares about flag order at all cares about the model flag most — it selects
/// the program's behaviour, where the other three qualify a run whose model is
/// already chosen.
///
/// This suite exists because the neighbouring one asserts ADJACENCY, which was
/// the right assertion while the decision was genuinely open and is not one now:
/// moving `model_args` to the end of the four leaves every adjacency assertion
/// green. Equality of the whole array is the only thing that can tell a decided
/// order from an accidental one.
///
/// `resume_args` is the one conditional absent here, because a FRESH dispatch has
/// no handle to send and a row with a flag and nothing to put after it appends
/// nothing at all. Its place between the workspace and the standing carrier is
/// pinned where a handle exists — the follow-up suites — and the three that a
/// first dispatch can render are pinned here, whole.
@Suite
struct TheModelArgumentsComeFirstOfTheConditionalArraysTests {

    private let root: URL
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-order-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        // A REAL records root, because this dispatch carries standing prose:
        // the carrier is a file cowork writes under its own root, and a registry
        // with nowhere to put one refuses the dispatch before any argv exists.
        registry = Registry(records: store, owner: Epoch.minted(), outputRoot: root)
    }

    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so no argv was ever built: \(error). \
                `model_args` is the key this slice adds.
                """)
            throw error
        }
    }

    private func dispatcher(_ configuration: Configuration) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    private func endEveryWorker(_ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids { _ = await registry.wait(id, for: .seconds(5)) }
    }

    /// Every conditional array a first dispatch can render, on ONE row. Three
    /// separate rows would let a build that ordered any pair wrongly pass, since
    /// no test would ever see two of them at once.
    private static let everyArray = """
    [cli.harness]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    model_args = ["-m", "opencode/{model}"]
    workspace_args = ["--cwd", "{workspace}"]
    standing_file = "{workspace}/.cowork-standing.md"
    standing_args = ["--rules={standing_file}"]
    """

    @Test func `puts the model arguments first of every conditional array`() async throws {
        let file = try configured(Self.everyArray)

        let id = try await dispatcher(file).dispatch(
            task: "summarise the release notes", backend: "harness/big-pickle",
            workspace: .granted(path: "/anywhere"), standing: "answer in British English")
        let spawn = try #require(control.spawns.first, """
            nothing was launched, so there is no argv for the order to be about
            """)
        // The carrier as the RECORD says cowork claimed it, which is an
        // independent source from the argv being judged — deriving the expected
        // path out of the argv would make this assertion agree with itself.
        let recorded = try store.record(id)
        let carrier = try #require(recorded?.standing?.claim?.path, """
            cowork claimed no standing carrier, so `standing_args` rendered against nothing and \
            this test has only two of the three arrays to order
            """)

        #expect(spawn.invocation.arguments == [
            "run", "summarise the release notes",
            "-m", "opencode/big-pickle",
            "--cwd", "/canonical/granted",
            "--rules=\(carrier)",
        ], """
            the argv is not the one the design decided. `args` first, then `model_args`, then \
            `workspace_args`, then `standing_args` — the model selects WHICH WORKER RUNS and the \
            other two qualify a run whose model is already chosen, so it goes ahead of both. \
            Ordering is observable to a real agent, so a build that chose differently is a \
            different product: \(spawn.invocation.arguments)
            """)
        await endEveryWorker([id])
    }
}

//: @use-case:end dispatch.model.the_model_arguments_come_first_of_the_conditional_arrays
