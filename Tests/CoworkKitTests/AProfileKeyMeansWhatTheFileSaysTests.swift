//: @use-case:dispatch.profiles.a_profile_keeps_up_with_the_models_a_provider_serves
import CoworkKit
import Foundation
import Testing

/// **Which key a member was written under is what decides the kind of thing it
/// grants, and the reader is the only place that decision is made.**
///
/// `ProfileTests` hand-builds every `Profile` it resolves —
/// `Profile(name: "local", members: [.cli("opencode"), .provider("omlx")])` —
/// so the whole of `Configuration.profile(named:from:)` sits underneath
/// everything it can see. A reader that turned `providers = ["omlx"]` into
/// `.cli("omlx")` leaves that suite perfectly green, and leaves a user with a
/// profile that grants a spawned process where they authorised an endpoint.
///
/// ```
///   [profile.local]                       what the reader must make of it
///   cli       = ["omlx"]        ->        .cli("omlx")          a spawned process
///   providers = ["omlx"]        ->        .provider("omlx")     whatever it serves
/// ```
///
/// So every fixture here is TEXT, read by the reader the product ships, and
/// every assertion is on what a dispatch is then allowed to do with it. The two
/// files below differ in one word and must come out opposite ways round — which
/// is what stops a reader that simply refuses everything, or grants everything,
/// passing either half.
@Suite
struct AProfileKeyMeansWhatTheFileSaysTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    /// The user's global file and the project's own file, each read by the
    /// reader that actually reads it.
    ///
    /// Nothing is hand-built: `Configuration.read(source:)` turns the global
    /// TOML into rows, providers and profiles, and `Configuration.selection(in:)`
    /// turns the project's `./cowork.toml` into a selection. Only the JOIN is
    /// spelled out, because the product has not built it yet — nothing in
    /// `Sources/` constructs a `Configuration` with a selection other than
    /// `.absent` — and every field carried across is the one the reader
    /// produced rather than one this suite invented.
    private func loaded(global: String, project: String) throws -> Configuration {
        let file: Configuration
        do {
            file = try Configuration.read(source: global)
        } catch {
            Issue.record("""
                the global configuration under test did not load at all, so no profile could be \
                applied to it: \(error)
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

    /// One name, claimed by BOTH a `[cli.*]` row and a `[provider.*]` row.
    ///
    /// Legal — the load only refuses the collision when the CLI row is
    /// model-aware — and it is the arrangement that makes the two keys tell
    /// each other apart at dispatch, because a bare `omlx` resolves to the CLI
    /// row whole (`BackendResolution` matches what the user wrote).
    private static func file(grantingKey key: String) -> String {
        """
        [cli.omlx]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:8062/v1"
        kind = "openai_compatible"

        [profile.local]
        \(key) = ["omlx"]
        """
    }

    // MARK: `providers` is not `cli` — the whole-provider member kind

    @Test func `a whole-provider grant does not reach the worker row of the same name`() async
        throws
    {
        // The observable half of ADR 012 clause 2. `providers = ["omlx"]`
        // authorises what the ENDPOINT is serving; the `[cli.omlx]` row in the
        // same file is a spawned process on this machine and was never named.
        // A reader that made `.cli("omlx")` of that line hands the project a
        // local worker it was never granted, and no amount of resolver testing
        // can see it, because the resolver is given exactly what it asks for.
        let file = try loaded(global: Self.file(grantingKey: "providers"),
                              project: #"profiles = ["local"]"#)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "omlx", workspace: .unconfined)
        }
        let refusal = try #require(failure, """
            a profile granting the PROVIDER omlx let a dispatch reach the [cli.omlx] worker row \
            instead. The project was authorised for an endpoint's models and received a process \
            on this machine
            """)

        #expect(control.calls.isEmpty, """
            and it started: \(control.calls). A spawn is a disclosure that no later refusal takes \
            back
            """)
        #expect(refusal.message.contains("not available to this project"), """
            the refusal reads as something other than a profile decision, which sends the caller \
            hunting in the wrong file: \(refusal.message)
            """)
        await endEveryWorker([])
    }

    @Test func `the same file granting the row by name does reach it`() async throws {
        // THE CONTROL, and without it the arm above is satisfied by a reader
        // that grants nothing at all. One word of the file changes —
        // `providers` becomes `cli` — and the same dispatch must now succeed.
        let file = try loaded(global: Self.file(grantingKey: "cli"),
                              project: #"profiles = ["local"]"#)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "omlx", workspace: .unconfined)

        #expect(control.spawns.count == 1, """
            a profile whose file says `cli = ["omlx"]` could not reach the row it names. The \
            member kinds are then indistinguishable in the direction that matters: everything is \
            refused, and the refusal above proves nothing
            """)
        await endEveryWorker([id])
    }

    @Test func `a whole-provider grant is valid with no worker row of that name in the file`()
        async throws
    {
        // The second face of the same reader defect, and the louder one: with
        // no `[cli.omlx]` row to land on, a `.cli("omlx")` member is refused as
        // a typo and takes the WHOLE configuration with it — including the rows
        // that are spelled correctly and have nothing to do with it.
        let file = try loaded(global: """
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:8062/v1"
        kind = "openai_compatible"

        [profile.local]
        providers = ["omlx"]
        """, project: #"profiles = ["local"]"#)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "zen", workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.message.contains("not available to this project"), """
            zen is outside the selected profile and that is all that is wrong here — but the \
            answer is not a profile decision: \(refusal.message)
            """)
        #expect(!refusal.message.contains("could not be resolved"), """
            a declared provider was read as an unconfigured CLI row, so a file with no mistake in \
            it is refused whole: \(refusal.message)
            """)
        await endEveryWorker([])
    }

    // MARK: `cli_models` splits once — a model's own name may carry slashes

    /// The spelling this product documents, and the reason the `cli_models`
    /// branch is deliberately not the `models` branch.
    private static let realModel = "omlx/Qwen3.6 35B A3B 8bit Coder"

    @Test func `a cli model grant keeps every slash after the first inside the model name`() async
        throws
    {
        // `opencode/omlx/Qwen3.6 35B A3B 8bit Coder` is a REAL backend name for
        // this product — one row, `opencode`, and one model whose own name
        // contains a slash. The row prefix is what has to be unambiguous;
        // everything after the first slash is the model's business, exactly as
        // `ModelBackend` treats it at dispatch. A reader splitting on every
        // slash refuses the whole file, so the user cannot authorise the model
        // at all — and `ProfileTests` never constructs a `.cliModel` selector,
        // so nothing there notices.
        let file = try loaded(global: """
        [cli.opencode]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]

        [profile.local]
        cli_models = ["opencode/\(Self.realModel)"]
        """, project: #"profiles = ["local"]"#)

        #expect(try file.visibleCLIModels() == ["opencode/\(Self.realModel)"], """
            the grant the file wrote is not the grant the project holds
            """)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "opencode/\(Self.realModel)",
                                                     workspace: .unconfined)
        let spawn = try #require(control.spawns.first, """
            the file authorised opencode/\(Self.realModel) and the dispatch could not reach it
            """)

        #expect(spawn.invocation.arguments.contains(Self.realModel), """
            it launched with a model other than the one authorised, so the grant and the \
            invocation disagree about what the name meant: \(spawn.invocation.arguments)
            """)
        await endEveryWorker([id])
    }

    @Test func `the models key beside it still refuses more than one slash`() throws {
        // THE PAIR THAT IS THE RULE. These two branches are three lines apart
        // and answer the same text differently on purpose: an endpoint selector
        // names a provider and a model and `a/b/c` is a selector nobody meant
        // to write, while a CLI selector names a row and then whatever the
        // model calls itself. Asserting only one of them leaves "split once"
        // and "split every time" indistinguishable in one direction.
        #expect(throws: Configuration.Invalid.self, """
            `models = ["anthropic/claude/opus"]` was accepted. An endpoint selector with two \
            slashes names no provider anybody declared, and taking it silently is how a profile \
            grants something nobody can point at
            """) {
            try Configuration.read(source: """
            [provider.anthropic]
            base_url = "http://127.0.0.1:8062/v1"
            kind = "openai_compatible"

            [profile.p]
            models = ["anthropic/claude/opus"]
            """)
        }

        let accepted = try Configuration.read(source: """
        [cli.anthropic]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]

        [profile.p]
        cli_models = ["anthropic/claude/opus"]
        """)

        #expect(accepted.profiles == [Profile(name: "p",
                                              members: [.cliModel(row: "anthropic",
                                                                  model: "claude/opus")])], """
            the identical text under `cli_models` was refused or re-split. The two keys then mean \
            the same thing, and the one spelling this product actually documents is unwritable
            """)
    }

    @Test(arguments: ["opencode", "/big-pickle", "opencode/", "", "/"])
    func `a cli model grant that names no row or no model is refused`(selector: String) {
        // The row prefix is the half that must be unambiguous, so the edges are
        // the ones where it is missing or empty. `opencode/a/b` is deliberately
        // NOT here: it is the accepted case above.
        #expect(throws: Configuration.Invalid.self) {
            try Configuration.read(source: """
            [cli.opencode]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "{model}"]

            [profile.p]
            cli_models = ["\(selector)"]
            """)
        }
    }
}
//: @use-case:end dispatch.profiles.a_profile_keeps_up_with_the_models_a_provider_serves
