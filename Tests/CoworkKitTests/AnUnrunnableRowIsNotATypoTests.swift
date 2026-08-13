//: @use-case:dispatch.profiles.a_typo_fails_loudly_and_an_outage_does_not
import CoworkKit
import Foundation
import Testing

/// **"This build cannot run it" is not "you never wrote it", and a profile
/// naming a rejected row is valid configuration rather than a mistake.**
///
/// The loud-typo machinery and the quiet-outage rule share one input: the set of
/// names the resolver is told exist. `Configuration.resolvedVisibility` folds
/// `unrunnableBackends` into that set precisely so a row the reader refused
/// keeps its NAME — the row is in the user's own file, and what is missing is a
/// way to run it.
///
/// ```
///   [cli.grok] with an executable cowork will not resolve
///        │
///        ├─ correct   name known, row unrunnable  -> "cannot be run by this build"
///        └─ if folded out  name unknown            -> the whole file is refused
/// ```
///
/// `ProfileTests` builds its own `BackendCatalogue` by hand for twelve of its
/// thirteen tests, and the one test that goes through `Configuration` supplies
/// only runnable descriptors — so a build that dropped the rejected names is
/// invisible to all of it. Here the catalogue is whatever the READER made of
/// real configuration text, and the assertions are on which of two very
/// different sentences a user is handed.
@Suite
struct AnUnrunnableRowIsNotATypoTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    /// The user's global file and the project's own file, each read by the
    /// reader that actually reads it. Only the join is spelled out here — see
    /// `AProfileKeyMeansWhatTheFileSaysTests` for why the product has none yet.
    private func loaded(global: String, project: String) throws -> Configuration {
        let file: Configuration
        do {
            file = try Configuration.read(source: global)
        } catch {
            Issue.record("""
                the global configuration under test did not load at all: \(error)
                """)
            throw error
        }
        let selection = try Configuration.selection(in: try CoworkTOML.read(project))
        return Configuration(backends: file.backends,
                             unrunnableBackends: file.unrunnableBackends,
                             configuredExecutables: file.configuredExecutables,
                             providers: file.providers,
                             declaredProviderPaths: file.declaredProviderPaths,
                             profiles: file.profiles,
                             selection: selection,
                             unimplemented: file.unimplemented,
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

    /// A row cowork will not resolve, beside one it will, and a profile naming
    /// both.
    ///
    /// `tools/grok` is a relative spelling: refused by
    /// `ExecutableResolution` on every machine, with no dependence on what
    /// happens to sit on this one's search path. An absolute pathname would NOT
    /// do — an absolute image that is absent at load is admitted deliberately,
    /// as a preflight fact rather than a rejected row.
    private static let rejectedBeside = """
    [cli.grok]
    executable = "tools/grok"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli.opencode]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.local]
    cli = ["grok", "opencode"]
    """

    // MARK: An outage keeps its name

    @Test func `a row this build cannot run still answers to its own name in a profile`() async
        throws
    {
        let file = try loaded(global: Self.rejectedBeside, project: #"profiles = ["local"]"#)

        // The premise, stated rather than assumed: this row really was rejected
        // by the reader, so what follows is about a name that exists in the
        // file and in no descriptor.
        #expect(file.backends["grok"] == nil, "the fixture stopped being a rejected row")
        #expect(file.unrunnableBackends["grok"] != nil, """
            the fixture stopped being a rejected row: nothing recorded why grok cannot run, so \
            this test would prove nothing about a name kept for a row that was refused
            """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "grok", workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.message.contains("cannot be run by this build"), """
            a row sitting in the user's own file was not answered as an unrunnable row: \
            \(refusal.message)
            """)
        #expect(!refusal.message.contains("could not be resolved"), """
            the loud-typo machinery fired at a row that is in the file. A name the reader kept \
            was treated as one nobody ever wrote, which sends a user looking for a spelling \
            mistake they did not make: \(refusal.message)
            """)
        await endEveryWorker([])
    }

    @Test func `a rejected row does not cost the project the rows that do work`() async throws {
        // The consequence that makes the rule worth having. Validation walks
        // EVERY declared profile, so a name dropped from the catalogue does not
        // merely spoil the dispatch that asked for it — it refuses the whole
        // configuration, and a user with two backends loses the one that is
        // fine.
        let file = try loaded(global: Self.rejectedBeside, project: #"profiles = ["local"]"#)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "opencode", workspace: .unconfined)

        #expect(control.spawns.count == 1, """
            opencode is spelled correctly, runnable, and named by the selected profile — and it \
            did not start. A row this build cannot run took its neighbour down with it
            """)
        await endEveryWorker([id])
    }

    // MARK: A typo is still loud

    @Test func `a profile naming a row that is nowhere in the file is refused by name`() async
        throws
    {
        // THE CONTROL. Keeping a rejected row's name must not be achieved by
        // accepting every name — the misspelling below appears in no `[cli.*]`
        // heading at all, and it has to stop the configuration where it was
        // written.
        let file = try loaded(global: """
        [cli.opencode]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [profile.local]
        cli = ["opencod"]
        """, project: #"profiles = ["local"]"#)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "opencode", workspace: .unconfined)
        }
        let refusal = try #require(failure, """
            a profile naming a backend nobody configured resolved quietly. A typo that resolves \
            is a project that mysteriously sees the wrong thing
            """)

        #expect(refusal.message.contains("could not be resolved"), """
            the misspelling was not answered as a configuration mistake: \(refusal.message)
            """)
        #expect(refusal.message.contains("opencod"), """
            and the refusal does not say which name was wrong, which is the whole of finding it \
            where it was made: \(refusal.message)
            """)
        #expect(control.calls.isEmpty, "and something started anyway: \(control.calls)")
        await endEveryWorker([])
    }

    // MARK: Discovery is a thing endpoints do, and only endpoints

    @Test func `a model on a worker row is available, and the same model on an endpoint is not`()
        throws
    {
        // `notCurrentlyDiscovered` is a claim about a QUESTION SOMEBODY ASKED:
        // the endpoint was probed and did not offer this model. Nothing probes
        // a `[cli.*]` row — there is no discovery for a spawned process — so
        // reporting one that way is cowork stating an outage it never went and
        // found out about, which is the same "not loaded" / "never configured"
        // confusion this row exists to prevent, pointing the other way.
        //
        // Both members come from ONE file and name the SAME model, so the two
        // answers cannot be a property of the name, the profile, or the
        // catalogue. They differ only in transport, which is the rule.
        //
        // **Asserted on `ProfileResolution.visibleBackends` rather than through
        // a dispatch, and that is a fact about the product.** `availability`
        // reaches no caller: `visibleCLIBackends`, `visibleModels` and
        // `visibleCLIModels` each map over the identity and drop it, and
        // nothing else in `Sources/` reads it. The widest layer that carries
        // the value is the resolver's own public answer, so that is where this
        // is pinned — and it is worth saying out loud that a rule ADR 012
        // clause 8 calls load-bearing is currently computed and never reported.
        let file = try Configuration.read(source: """
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]

        [provider.remote]
        base_url = "http://127.0.0.1:8062/v1"
        kind = "openai_compatible"

        [profile.local]
        cli_models = ["zen/big-pickle"]
        models = ["remote/big-pickle"]
        """)

        // The catalogue a real configuration hands the resolver, built the way
        // `Configuration.resolvedVisibility` builds it: every configured name,
        // and nothing discovered — because reading a file asks no endpoint
        // anything.
        let catalogue = BackendCatalogue(
            cli: Set(file.backends.keys).union(file.unrunnableBackends.keys),
            providers: Set(file.providers.keys))

        let visible = try ProfileResolution.visibleBackends(selecting: .selecting(["local"]),
                                                            from: file.profiles, of: catalogue)

        let worker = try #require(
            visible.first { $0.identity == .cliModel(row: "zen", model: "big-pickle") }, """
            the `cli_models` grant reached the resolver as nothing at all: \(visible)
            """)
        let endpoint = try #require(
            visible.first { $0.identity == .model(provider: "remote", model: "big-pickle") }, """
            the `models` grant reached the resolver as nothing at all: \(visible)
            """)

        #expect(worker.availability == .available, """
            a model on a [cli.*] row was reported as \(worker.availability) — an outage nobody \
            went and observed. There is no discovery for a spawned process, so there is no \
            question this answer could be answering
            """)
        #expect(endpoint.availability == .notCurrentlyDiscovered, """
            the same model on a declared PROVIDER was reported as \(endpoint.availability) with \
            nothing discovered from that provider. If both transports answer `available`, the \
            arm above is satisfied by a build that never reports an outage at all
            """)
    }
}
//: @use-case:end dispatch.profiles.a_typo_fails_loudly_and_an_outage_does_not
