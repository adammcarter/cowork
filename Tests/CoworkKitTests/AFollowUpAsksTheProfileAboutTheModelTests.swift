//: @use-case:dispatch.model.a_follow_up_asks_the_profile_about_the_model
// `@testable` to measure a fingerprint the way a dispatch does and to mint the
// identifiers a planted record is filed under — both internal on purpose.
@testable import CoworkKit
import Foundation
import Testing

/// A follow-up cannot reach a model this project's profile would refuse a FRESH
/// dispatch to.
///
/// `dispatch` draws the distinction the whole profile design rests on: a
/// model-CLI route is permitted by a `cli_models` grant and NEVER by the row's
/// own, because a `.cli("zen")` that granted every model the harness gains next
/// month is the wildcard ADR 012 clause 2 refuses. `follow_up` resolves
/// separately and has to ask the same question — and nothing pinned that it
/// does:
///
/// ```
///   Dispatcher.swift:958        model == nil  →  visibleCLIBackends contains the ROW
///                               model != nil  →  visibleCLIModels contains ROW/MODEL
///         │
///         └── simplify that to the row alone, which is what anybody tidying
///             this would do, and a follow-up walks straight through a wall a
///             fresh dispatch is refused by. The suite stays green.
/// ```
///
/// A profile change is somebody's decision. It is not follow_up's to overrule,
/// and a lineage pointer is not an exemption from it.
@Suite
struct AFollowUpAsksTheProfileAboutTheModelTests {

    private let root: URL
    private let store: FileSystemDispatchRecords
    private let registry: Registry
    private let control = RecordingProcessControl()
    private let events = RecordingProcessEventSource()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("follow-up-profile-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
        registry = Registry(records: store, owner: Epoch.minted())
    }

    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so no profile could be applied to it: \
                \(error)
                """)
            throw error
        }
    }

    /// The same file as a PROJECT sees it, having selected these profiles. A
    /// project selects and never declares (ADR 012 clause 1), and the reader
    /// takes the selection from the project's own `./cowork.toml`.
    private func selecting(_ names: [String], in file: Configuration) -> Configuration {
        Configuration(backends: file.backends, unrunnableBackends: file.unrunnableBackends,
                      configuredExecutables: file.configuredExecutables,
                      providers: file.providers, profiles: file.profiles,
                      selection: .selecting(names), unimplemented: file.unimplemented,
                      retention: file.retention)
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

    /// A model-aware row with both halves of the continuation contract, a
    /// bystander so every refusal has something to offer, and the two profiles
    /// the arms below select between.
    private static let file = """
    [cli.zen]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    model_args = ["-m", "opencode/{model}"]
    continuation_field = "session_id"
    resume_args = ["--resume", "{resume}"]

    [cli.helper]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.rowonly]
    cli = ["zen", "helper"]

    [profile.narrow]
    cli = ["helper"]
    cli_models = ["zen/big-pickle"]

    [profile.sibling]
    cli = ["helper"]
    cli_models = ["zen/ling-3.0-tiny-free"]
    """

    /// A settled model-CLI dispatch that really issued a handle, filed under the
    /// route it really took.
    private func plantModelCLIDispatch(model: String, running descriptor: Descriptor,
                                       issuing handle: String) async throws -> DispatchID {
        let id = DispatchID()
        let name = "zen/\(model)"
        let evidence = ContinuationEvidence(
            fingerprint: ContinuationFingerprint.measuring(
                name, descriptor, committing: await registry.continuationCommitment()))
        _ = try store.write(DispatchRecord(id: id, backend: name, task: "the earlier work",
                                           workspace: nil, continuation: evidence,
                                           route: .modelCLI(row: "zen", model: model)))
        // Handed over before it is settled: `queued` cannot reach `succeeded`,
        // because success means a worker ran and none did (ADR 018 clause 1).
        _ = try store.start(id)
        _ = try store.settle(
            id, as: Verdict(state: .succeeded, strength: .exitCodeOnly),
            with: RetainedOutput(standardOutput: Transcript(
                text: #"{"session_id":"\#(handle)","text":"done"}"#)))
        return id
    }

    // MARK: A row grant does not carry a follow-up to a model

    @Test func `refuses a follow up whose profile names the row and not the model`() async throws {
        // The one the simplification would break. `cli = ["zen"]` permits a BARE
        // dispatch to zen — which a model-aware row refuses anyway — and it says
        // nothing about `zen/big-pickle`. A fresh dispatch under this profile is
        // refused as masked; a follow-up asking the same file the same question
        // has to reach the same answer, or the lineage pointer is a way round a
        // decision somebody made.
        let file = try configured(Self.file)
        let predecessor = try await plantModelCLIDispatch(
            model: "big-pickle", running: try #require(file.backends["zen"]),
            issuing: "H-PROFILE-1")

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.selecting(["rowonly"], in: file))
                .followUp(predecessor.value, task: "continue")
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            a follow-up LAUNCHED a model this project's profile never named. The grant covers the \
            ROW, and a row grant that reached every model the harness offers is the wildcard the \
            profile vocabulary exists to refuse: \(control.spawns.map(\.invocation.arguments))
            """)
        #expect(refusal.message.contains("follow_up.backend_not_visible"), """
            it was refused for some other reason, which would pass this test against a build that \
            never asked the profile at all: \(refusal.message)
            """)
        #expect(refusal.message.contains("zen/big-pickle"), """
            and the refusal does not name what the record kept, so the caller is told about a row \
            name they never typed: \(refusal.message)
            """)
    }

    // MARK: A model grant carries exactly its own model

    @Test func `launches a follow up whose profile names that exact CLI model`() async throws {
        // WITHOUT THIS the rule above is satisfiable by refusing every profiled
        // follow-up, which would make a `cli_models` grant unusable for the one
        // thing it exists for. The profile names this row and this model, so the
        // conversation continues — with the model the RECORD kept.
        let file = try configured(Self.file)
        let predecessor = try await plantModelCLIDispatch(
            model: "big-pickle", running: try #require(file.backends["zen"]),
            issuing: "H-PROFILE-2")

        let id = try await dispatcher(selecting(["narrow"], in: file))
            .followUp(predecessor.value, task: "continue")
        let spawn = try #require(control.spawns.first, """
            a profile naming this exact row and this exact model could not continue its own \
            dispatch. A grant nobody can follow up on is a conversation that ends at its first turn
            """)

        #expect(spawn.invocation.arguments.contains("opencode/big-pickle"), """
            it launched without the model the record kept: \(spawn.invocation.arguments)
            """)
        #expect(spawn.invocation.arguments.contains("H-PROFILE-2"), """
            and the handle the predecessor issued was not sent back: \(spawn.invocation.arguments)
            """)
        await endEveryWorker([id])
    }

    @Test func `refuses a follow up whose profile names a sibling of that model`() async throws {
        // The other half of the grant, and the one that stops `cli_models`
        // becoming the wildcard by the back door. Naming `zen/ling-3.0-tiny-free`
        // names ONE model, and a follow-up to `zen/big-pickle` under it is
        // reaching something the profile never authorised.
        let file = try configured(Self.file)
        let predecessor = try await plantModelCLIDispatch(
            model: "big-pickle", running: try #require(file.backends["zen"]),
            issuing: "H-PROFILE-3")

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.selecting(["sibling"], in: file))
                .followUp(predecessor.value, task: "continue")
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            a grant for one model carried a follow-up to a sibling it never named: \
            \(control.spawns.map(\.invocation.arguments))
            """)
        #expect(refusal.message.contains("follow_up.backend_not_visible"), """
            and it was refused for some other reason entirely: \(refusal.message)
            """)
    }
}

//: @use-case:end dispatch.model.a_follow_up_asks_the_profile_about_the_model
