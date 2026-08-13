// Serves `dispatch.profiles.the_running_server_actually_applies_the_projects_selection`,
// and carries no marker: that row is about the RUNNING SERVER, so its anchor is
// `TheServerAppliesTheProjectsOwnSelectionJourney`, which drives the real
// binary. This suite is the same rule one layer down, where a failure names the
// join rather than a tool. Both run for the row; see
// `use-cases/verifiers/journeys.tsv`.
import CoworkKit
import Foundation
import Testing

/// **The selection has to travel from the file to the snapshot, and NOTHING in
/// this suite is allowed to carry it by hand.**
///
/// Seventy-one profile tests exist in this target and not one of them obtains a
/// non-`.absent` selection from `Configuration.read`, because until now that was
/// structurally impossible: `read` took no project at all, and `selection:` on
/// the memberwise `init` defaulted to `.absent`. Fifty-one of them therefore
/// build the snapshot themselves, and fourteen spell out the join in a private
/// `loaded(global:project:)` helper —
/// `AProfileKeyMeansWhatTheFileSaysTests.swift:49-70`, copied near-identically
/// into `ADuplicateSelectionSurvivesTheReaderTests` and
/// `AnUnrunnableRowIsNotATypoTests`. Those helpers say why in their own
/// comments: *"Only the JOIN is spelled out, because the product has not built
/// it yet."*
///
/// That is the whole defect in one sentence. Every masking rule in the build is
/// correct, and every one of them is fed a value the product never produces. So
/// this suite has exactly one rule: the `Configuration` under test comes out of
/// the reading path whole, and the assertion is on what a DISPATCH is then
/// allowed to do with it.
///
/// ```
///   global    [cli.alpha] [cli.secret] [profile.safe] cli = ["alpha"]
///   project   profiles = ["safe"]        ->  alpha admitted, secret REFUSED
///   project   profiles = []              ->  neither, and no spawn either
/// ```
///
/// The refusal is asserted through `Dispatcher` rather than through
/// `visibleCLIBackends()` alone, because a set is not a decision. What the
/// measured defect actually cost was a spawned process that received the task
/// text, so what has to be asserted is that no process was asked for.
@Suite
struct TheSelectionTheReaderProducedIsWhatMasksTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    private static let global = """
    [cli.alpha]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.secret]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.safe]
    cli = ["alpha"]
    """

    /// The global file and the project's own file, each read by the reader that
    /// ships — and joined by the product rather than by this suite.
    private func loaded(project text: String?) throws -> Configuration {
        let project = try ProjectDirectory()
        if let text { try project.writingProjectFile(text) }
        return try Configuration.read(
            source: Self.global,
            project: try ProjectConfiguration.read(projectRoot: project.path))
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

    /// The task text, which is the thing a masked backend must never receive.
    private static let canaryTask = "CANARY-TASK-TEXT-MUST-NOT-REACH-A-MASKED-BACKEND"

    // MARK: A8 — the reading path masks

    @Test func `a backend outside the projects selection is refused, with no hand-written join`()
        async throws
    {
        let file = try loaded(project: #"profiles = ["safe"]"#)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: Self.canaryTask,
                                                     backend: "secret", workspace: .unconfined)
        }
        let refusal = try #require(failure, """
            a project whose own file selects `safe` — which names `alpha` and nothing else — was \
            allowed to dispatch to `secret`. The selection the reader produced never reached the \
            snapshot, so every masking rule in this build is unreachable from the product
            """)

        #expect(control.calls.isEmpty, """
            and a process was asked for: \(control.calls). A spawn carrying the task is a \
            disclosure no later refusal takes back
            """)
        #expect(!control.calls.description.contains(Self.canaryTask), """
            the task text reached a masked backend's launch
            """)
        #expect(refusal.message.contains("not available to this project"), """
            the refusal reads as something other than a profile decision, which sends the caller \
            hunting in the wrong file: \(refusal.message)
            """)
        await endEveryWorker([])
    }

    @Test func `the backend the selection does name is still reachable through the same path`()
        async throws
    {
        // THE CONTROL. Without it the arm above is satisfied by a join that
        // refuses everything — which would pass every refusal test in this
        // slice and leave the product unusable.
        let file = try loaded(project: #"profiles = ["safe"]"#)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "alpha", workspace: .unconfined)

        #expect(control.spawns.count == 1, """
            a project selecting a profile that names `alpha` could not reach `alpha`. Masking is \
            then indistinguishable from refusing everything, and the refusal beside this proves \
            nothing
            """)
        await endEveryWorker([id])
    }

    // MARK: A3 — an empty selection asks for nothing and receives nothing

    @Test func `an empty selection read from the file leaves no backend the project can name`()
        async throws
    {
        // `profiles = []` and no `profiles` key are DIFFERENT STATEMENTS (ADR
        // 005 clause 9), and the reader is the only place that difference can be
        // lost. A reader that folded the empty list into `.absent` would hand a
        // project that asked for nothing every backend its user has — which is
        // the legacy defect this rule was written from.
        let file = try loaded(project: "profiles = []")

        #expect(try file.visibleCLIBackends() == [], """
            an explicitly empty selection came back as \
            \(String(describing: try? file.visibleCLIBackends())). `nil` here means "no selection \
            at all", which is every backend the user has — the exact opposite of what this file \
            asked for
            """)

        for backend in ["alpha", "secret"] {
            let failure = await #expect(throws: Dispatcher.Failure.self) {
                try await self.dispatcher(file).dispatch(task: Self.canaryTask,
                                                         backend: backend,
                                                         workspace: .unconfined)
            }
            #expect(failure != nil, """
                a project whose file says `profiles = []` reached `\(backend)`
                """)
        }
        #expect(control.calls.isEmpty, """
            and a process was asked for: \(control.calls)
            """)
        await endEveryWorker([])
    }
}
//: @use-case:end dispatch.profiles.the_running_server_actually_applies_the_projects_selection
