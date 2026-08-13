//: @use-case:dispatch.model.a_profile_must_name_a_model_before_a_project_may_run_it
import CoworkKit
import Foundation
import Testing

/// A profile that names a ROW does not thereby grant every model that row can
/// reach, and a permission written for one transport does not survive the row
/// changing to the other.
///
/// ```
///   .cli("zen")                            permits a BARE dispatch to zen
///                                          (which a model-aware row refuses anyway)
///   .model(provider: "zen", model: "x")    permits the ENDPOINT zen/x
///   .cliModel(row: "zen", model: "x")      permits the CLI zen/x          NEW
/// ```
///
/// v3 said `.cli("zen")` should permit every model that row can reach. Round 3
/// refused it with ADR 012's own argument: the enum has the shape it does
/// because "there is no wildcard and no pattern, because a member that matches
/// by shape would let a backend added later join a profile nobody revisited" —
/// and a `.cli("zen")` granting every future model the harness gains is that
/// wildcard wearing a different name.
///
/// v4 then reused `.model(provider:model:)` for both transports, and round 4
/// killed that too:
///
/// ```
///   a profile permits  .model(provider: "zen", model: "x")   for [provider.zen]
///         │
///         ├── user removes [provider.zen], adds a model-aware [cli.zen]
///         └── the UNCHANGED profile now permits a CLI worker on this machine
/// ```
///
/// Authorization that cannot tell an HTTP request from a spawned process is not
/// authorization. **And the refusal has to say which wall it hit**: a configured
/// row the active profile does not permit must not read as `no such backend`,
/// because that sends somebody hunting in the wrong file.
///
/// One thing this suite deliberately does NOT pin: how `.cliModel` is SPELT in a
/// `[profile.*]` table. The design names the enum case and never the TOML key,
/// so a test asserting one would be inventing config surface. What is pinned is
/// that a row selector does not reach a model and that an endpoint selector does
/// not reach a worker — which is the whole of what round 3 and round 4 bought.
@Suite
struct AProfileMustNameAModelToPermitItTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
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

    /// The same file as a PROJECT sees it, having selected these profiles.
    ///
    /// A project selects and never declares (ADR 012 clause 1), and the reader
    /// takes the selection from the project's own `./cowork.toml` — so it is
    /// applied here rather than written into the global file, which is the only
    /// arrangement that is actually the product's.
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

    /// A model-aware row, a bystander so a masking refusal has something to
    /// offer, and a profile naming only the ROW.
    private static let rowOnlyProfile = """
    [cli.zen]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    model_args = ["-m", "opencode/{model}"]

    [cli.helper]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [profile.safe]
    cli = ["helper"]
    """

    // MARK: A row selector does not reach a model

    @Test func `a profile naming only the row does not permit a model on it`() async throws {
        let file = try configured(Self.rowOnlyProfile + """

        [profile.everything]
        cli = ["zen", "helper"]
        """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.selecting(["everything"], in: file))
                .dispatch(task: "summarise the release notes", backend: "zen/big-pickle",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            a project whose profile names the ROW ran a worker on a model nobody authorised. \
            That grant would cover every model the harness gains next month too, which is the \
            wildcard ADR 012 clause 2 exists to refuse: \(control.calls)
            """)
        #expect(refusal.message.contains("not available to this project"), """
            a configured row the profile does not permit read as something else entirely. \
            "somebody decided you may not use this" and "this does not exist" have different \
            fixes, and this build already has the right refusal for it: \(refusal.message)
            """)
        #expect(!refusal.message.contains("no such backend"), """
            it read as an unknown backend, which sends the caller hunting in the wrong file: \
            \(refusal.message)
            """)
        #expect(refusal.message.contains("helper"), """
            and it does not list what this project CAN reach, so a caller is told no and has \
            nowhere to go next: \(refusal.message)
            """)
    }

    @Test func `a project that selects no profiles may name a model on a row`() async throws {
        // The control, and it is what stops "refuse every qualified name" from
        // passing the whole file. A project that selects no profiles may name
        // everything the user authorised — and that is most of them, which is
        // why the new selector costs nothing in the common case.
        let file = try configured(Self.rowOnlyProfile)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                    backend: "zen/big-pickle",
                                                    workspace: .unconfined)
        let spawn = try #require(control.spawns.first, """
            an unfiltered project could not reach a model on its own row at all
            """)

        #expect(spawn.invocation.arguments.contains("opencode/big-pickle"), """
            and the model it named did not reach the worker: \(spawn.invocation.arguments)
            """)
        #expect(!id.value.isEmpty)
        await endEveryWorker([id])
    }

    // MARK: An endpoint selector does not reach a worker

    @Test func `an endpoint selector and a model aware row of one name cannot both be loaded`()
        throws
    {
        // **This replaces a test that passed for the wrong reason**, and the
        // finding underneath it is worth more than the test was.
        //
        // Round 4's scenario is a profile permitting the ENDPOINT `zen/x`, the
        // provider row then swapped for a model-aware `[cli.zen]`, and the
        // unchanged profile now reaching a spawned process. Staged literally,
        // the fixture is MALFORMED: with `[provider.zen]` deleted the profile
        // names an undeclared provider, `ProfileResolution` refuses it, and the
        // dispatch comes back `unusableConfiguration` — which satisfies every
        // assertion about transport while having nothing to do with transport.
        //
        // The scenario cannot be built the other way either. `[provider.zen]`
        // present beside a model-aware `[cli.zen]` is the collision this slice
        // refuses at LOAD. So:
        //
        // ```
        //   [provider.zen] gone     profile names an undeclared provider
        //                           → the whole configuration is unusable
        //   [provider.zen] present  the load-time collision
        //                           → the file is refused outright
        // ```
        //
        // There is no third arrangement, so what is pinned here is the closure
        // itself: the two rules leave no configuration in which an endpoint
        // permission could ever address a worker. The POSITIVE grant that
        // actually needs building is the `.cliModel` arm below.
        //
        // **BY ITS CASE, not by what it is not.** The first version of this
        // assertion only ruled `unknownKey` out, which could not tell "refused
        // for the collision" from "refused for anything else at all"; the case
        // exists now and is named.
        #expect(throws: Configuration.Invalid.modelAwareRowCollidesWithProvider(
            table: "cli.zen", provider: "provider.zen")) {
            try Configuration.read(source: """
            [cli.zen]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "opencode/{model}"]

            [cli.helper]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"

            [provider.zen]
            base_url = "http://127.0.0.1:1/v1"
            kind = "openai_compatible"

            [profile.legacy]
            cli = ["helper"]
            models = ["zen/big-pickle"]
            """)
        }
    }

    @Test func `an endpoint grant reaches no worker once the provider row is gone`() async throws {
        // **THE ARM THE CHECKLIST NAMES, and it was argued in a comment rather
        // than run.** Round 4's scenario staged the only way it can be staged:
        // the profile permits the ENDPOINT `zen/big-pickle`, `[provider.zen]` is
        // gone, and a model-aware `[cli.zen]` now answers to that prefix. The
        // unchanged permission must not become authority over a spawned process.
        //
        // ```
        //   [profile.legacy] models = ["zen/big-pickle"]   written for an ENDPOINT
        //         │
        //         ├── [provider.zen] deleted, model-aware [cli.zen] added
        //         └── the permission must reach NOTHING
        // ```
        //
        // WHAT THIS PINS IS THE OUTCOME, and deliberately not the wording. The
        // closure is held by TWO rules in different files — `ProfileResolution`
        // refusing a profile that names an undeclared provider, and the load
        // collision refusing the other arrangement — and neither is this slice's
        // to re-decide here. What may never happen is a worker starting, and
        // that is what is asserted.
        let file = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]

        [cli.helper]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [profile.legacy]
        cli = ["helper"]
        models = ["zen/big-pickle"]
        """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.selecting(["legacy"], in: file))
                .dispatch(task: "summarise the release notes", backend: "zen/big-pickle",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure, """
            a permission written for an HTTP request was honoured against a CLI row of the same \
            name. Authorization that cannot tell a request from a spawned process is not \
            authorization
            """)

        #expect(control.calls.isEmpty, """
            a WORKER RAN on an endpoint permission. The profile names `zen/big-pickle` as a model \
            served by a provider row that no longer exists, and nothing about it has ever said \
            anything about spawning a process on this machine: \(control.calls)
            """)
        #expect(refusal.kind == "refused", """
            and it came back as cowork failing at its own job rather than as something in the \
            user's own files to correct: \(refusal.message)
            """)
        #expect(refusal.message.contains("zen"), """
            the answer names neither the dispatch nor the profile that refused it, so nobody can \
            find the line: \(refusal.message)
            """)
    }

    // MARK: The grant that has to exist, or the row is unreachable

    @Test func `a profile naming the CLI model permits exactly that model and no other`() async
        throws
    {
        // **RED's spelling, stated as a choice.** The design names the selector
        // `.cliModel(row:model:)` and never says how a `[profile.*]` table
        // writes it; `cli = [...]`, `providers = [...]` and `models = [...]` are
        // the three keys that exist, and none of them can say "this row, this
        // model". RED picks `cli_models = ["zen/big-pickle"]`, matching the
        // `provider/model` spelling `models` already uses and the `cli` key it
        // qualifies. Green may rename the key; what may not change is that a
        // profile CAN grant a model-CLI route, because without this every
        // profile test in this file is a refusal and a build that refused every
        // profiled `row/model` dispatch would pass the whole suite.
        let file = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]

        [cli.helper]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [profile.narrow]
        cli = ["helper"]
        cli_models = ["zen/big-pickle"]
        """)

        let id = try await dispatcher(selecting(["narrow"], in: file))
            .dispatch(task: "summarise the release notes", backend: "zen/big-pickle",
                      workspace: .unconfined)
        let spawn = try #require(control.spawns.first, """
            a profile that names this exact row and this exact model could not reach it. A \
            selector nobody can satisfy is a row that cannot be used under any profile at all
            """)

        #expect(spawn.invocation.arguments.contains("opencode/big-pickle"), """
            it launched, and not with the model the profile authorised: \
            \(spawn.invocation.arguments)
            """)
        await endEveryWorker([id])
    }

    @Test func `a profile naming one CLI model does not permit its siblings`() async throws {
        // The other half, and the one that stops the new selector becoming the
        // wildcard round 3 refused. Naming `zen/big-pickle` is naming ONE model,
        // exactly as `.model(provider:model:)` names one — a grant that reached
        // `zen/anything-else` would let every model the harness gains next month
        // into a profile nobody revisited.
        let file = try configured("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]

        [cli.helper]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [profile.narrow]
        cli = ["helper"]
        cli_models = ["zen/big-pickle"]
        """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.selecting(["narrow"], in: file))
                .dispatch(task: "summarise the release notes", backend: "zen/ling-3.0-tiny-free",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            a profile naming one model reached a sibling it never named: \(control.calls)
            """)
        #expect(refusal.message.contains("not available to this project"), """
            and the refusal reads as something other than a profile decision, which sends the \
            caller to the wrong file: \(refusal.message)
            """)
    }

    @Test func `a profile permitting an endpoint model still permits that endpoint`() async
        throws
    {
        // The mirror, and without it the rule above is satisfiable by ignoring
        // `models` selectors altogether. Port 1 on the loopback, so the dispatch
        // is ADMITTED here and the request going nowhere belongs to another
        // suite.
        let file = try configured("""
        [cli.helper]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [provider.elsewhere]
        base_url = "http://127.0.0.1:1/v1"
        kind = "openai_compatible"

        [profile.legacy]
        cli = ["helper"]
        models = ["elsewhere/x"]
        """)

        do {
            let id = try await dispatcher(selecting(["legacy"], in: file))
                .dispatch(task: "summarise the release notes", backend: "elsewhere/x",
                          workspace: .unconfined)
            #expect(!id.value.isEmpty, "an admitted endpoint dispatch is named by an identifier")
        } catch {
            Issue.record("""
                a profile that names this exact endpoint model no longer permits it: \(error)
                """)
        }
        #expect(control.calls.isEmpty, "an endpoint dispatch reached the process seam")
    }

    // MARK: The masking refusal, unchanged for rows

    @Test func `a masked plain row is still refused as masked rather than as absent`() async
        throws
    {
        // A guard on the rule this slice reuses. `maskedBackend` names the
        // backend and lists what the profile does allow, and a model-CLI route
        // uses that one — so a change that gave the new route its own refusal
        // would be visible here as this one drifting.
        let file = try configured(Self.rowOnlyProfile)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(self.selecting(["safe"], in: file))
                .dispatch(task: "summarise the release notes", backend: "zen",
                          workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.message.contains("not available to this project"), "\(refusal.message)")
        #expect(refusal.message.contains("helper"), "\(refusal.message)")
        #expect(control.calls.isEmpty)
    }
}

//: @use-case:end dispatch.model.a_profile_must_name_a_model_before_a_project_may_run_it
