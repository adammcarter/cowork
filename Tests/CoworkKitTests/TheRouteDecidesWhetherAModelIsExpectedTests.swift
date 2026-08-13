//: @use-case:dispatch.model.the_route_decides_whether_a_model_is_expected
import CoworkKit
import Foundation
import Testing

/// Resolution answers with a typed ROUTE, and the two refusals judge the route
/// rather than the string that produced it.
///
/// ```
///   exactCLI (row, model: nil)     the name matched a row, whole. never a model.
///   provider (row, model: x)       [provider.*], as today
///   modelCLI (row, model: x)       NEW — [cli.*] that declares model_args
/// ```
///
/// v1 wrote these as rules about a dispatch STRING, and round 1 showed that is
/// where they go wrong: `[cli."zen/big-pickle"]` is a legal row name, it wins on
/// the exact-name path, and it carries NO dispatch-time model even though the
/// string it was named by contains a slash. An implementation reading "contains
/// a slash" as "a model was supplied" would inject `big-pickle` into a row the
/// user named whole.
///
/// | | Situation | Must | Why |
/// |---|---|---|---|
/// | 1 | CLI route, row declares `model_args`, no model | **refuse** | measured: the token reaches the worker verbatim |
/// | 2 | CLI route, row declares no `model_args`, a model | **refuse** | the model would be silently dropped |
///
/// **Refusal 1 is the one this slice exists for, and it is a measured bug rather
/// than a hypothetical.** Spiked 2026-08-09 against the real binary: a `[cli.zen]`
/// carrying `{model}` in its args, dispatched as `zen`, SPAWNED — and the worker
/// was handed `-m opencode/{model}` verbatim. Nothing refuses it today. So the
/// assertion that matters most in this file is not the refusal's wording; it is
/// that **nothing reached the process seam.**
///
/// Neither refusal can be a warning. A dispatch that names a model and gets a
/// different one is exactly the class of bug this repo's verdict-strength rule
/// exists to prevent: cowork would be stating something it had not established.
@Suite
struct TheRouteDecidesWhetherAModelIsExpectedTests {

    let control = RecordingProcessControl()
    let events = RecordingProcessEventSource()
    let records = DispatchRecordsSpy()
    let registry: Registry

    init() {
        registry = Registry(records: records, owner: Epoch.minted())
    }

    /// The file this suite is about, or a legible failure saying it did not
    /// load. Every configuration below declares `model_args`, which is the whole
    /// slice — so a read that refuses is the behaviour being absent rather than
    /// a fixture being wrong, and it says so here rather than as a bare throw.
    private func configured(_ toml: String) throws -> Configuration {
        do {
            return try Configuration.read(source: toml)
        } catch {
            Issue.record("""
                the configuration under test did not load, so nothing in it could be dispatched \
                to: \(error). `model_args` is the key this whole slice adds; until the reader \
                accepts it there is no model-aware row for a route to be about.
                """)
            throw error
        }
    }

    private func dispatcher(_ configuration: Configuration) -> Dispatcher {
        Dispatcher(configuration: configuration, registry: registry, control: control,
                   events: { [events] in events }, workspaces: WorkspacesStub())
    }

    /// End every worker this test started. The exit notice is armed by the spawn
    /// and withheld until here, so a dispatch that returned stays live until a
    /// test asks for its ending.
    private func endEveryWorker(_ ids: [DispatchID]) async {
        for identifier in control.spawnedIdentifiers {
            control.markExited(identifier, status: 0)
        }
        events.release()
        for id in ids { _ = await registry.wait(id, for: .seconds(5)) }
    }

    // MARK: The fixtures

    /// A model-aware row, a plain row, and an exact row whose own NAME carries a
    /// slash — the three shapes every branch below has to tell apart.
    private static let everyShape = """
    [cli.zen]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"
    model_args = ["-m", "opencode/{model}"]

    [cli.plain]
    executable = "/bin/sh"
    args = ["run", "{task}"]
    task_delivery = "argv"

    [cli."zen/big-pickle"]
    executable = "/bin/sh"
    args = ["whole", "{task}"]
    task_delivery = "argv"
    """

    // MARK: Refusal 1 — a model-aware row, dispatched bare

    @Test func `refuses a bare dispatch to a row that takes a dispatch time model`() async throws {
        let file = try configured(Self.everyShape)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "zen", workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            THE MEASURED BUG. A model-aware row dispatched bare reached the process seam, which \
            means a worker was handed `-m opencode/{model}` with the token still in it. Every \
            other assertion in this test is about wording; this one is about whether the user's \
            agent ran on a model nobody named. Calls: \(control.calls)
            """)
        #expect(refusal.kind == "refused", """
            a row that needs a model and was given none is the caller's to correct, not cowork \
            failing at its own job: \(refusal.message)
            """)
        #expect(refusal.message.contains("zen"), """
            the refusal does not name what was asked for, so a caller cannot tell which of \
            several backends it got wrong: \(refusal.message)
            """)
        #expect(refusal.message.lowercased().contains("model"), """
            and it does not say that a MODEL is the thing that is missing — which is the whole \
            of what the caller has to do differently: \(refusal.message)
            """)
        #expect(!refusal.message.contains("no such backend"), """
            a row sitting in the user's own file came back as one that does not exist. Cowork \
            does not deny things the user can see in their configuration: \(refusal.message)
            """)
    }

    @Test func `still dispatches a bare name to a row that takes no model`() async throws {
        // The control on refusal 1's other end, and it is not decoration: a
        // build that refused every bare dispatch would pass the test above while
        // breaking every backend anybody has.
        let file = try configured(Self.everyShape)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                    backend: "plain", workspace: .unconfined)

        #expect(!id.value.isEmpty, "an admitted dispatch is named by an identifier")
        #expect(control.spawns.count == 1, """
            an ordinary row with no model mechanism did not start a worker: \(control.calls)
            """)
        await endEveryWorker([id])
    }

    // MARK: Refusal 2 — a plain row, dispatched with a model

    @Test func `refuses a model against a row that declares no model mechanism`() async throws {
        let file = try configured(Self.everyShape)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "plain/big-pickle",
                                                     workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, "a refused dispatch touched the process seam")
        #expect(refusal.kind == "refused")
        #expect(refusal.message.contains("plain"), """
            the refusal does not name the row the caller was reaching for: \(refusal.message)
            """)
        #expect(refusal.message.lowercased().contains("model"), """
            the caller named a model and is not told that the model is the problem. Today this \
            comes back as `no such backend`, which sends somebody to check a row name that was \
            right — and the real hazard is the OTHER build, one that drops the model silently \
            and runs whatever the row was baked with: \(refusal.message)
            """)
    }

    @Test func `refuses a model against a legacy row whose args merely contain the token`() async
        throws
    {
        // Round 3's hazard, at the dispatch end. A row with a literal `{model}`
        // in `args` and no `model_args` is NOT model-aware, so `generator/x`
        // stays refused exactly as it was before this slice — a namespace nobody
        // opted into does not open because of a coincidence of text.
        let file = try configured("""
        [cli.generator]
        executable = "/bin/sh"
        args = ["--template", "{model}", "{task}"]
        task_delivery = "argv"
        """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "generator/anything",
                                                     workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(refusal.kind == "refused")
        #expect(control.calls.isEmpty, """
            a row that never declared the mechanism launched under a qualified name. That is the \
            silent upgrade the separate array exists to prevent: `anything` would have been \
            substituted into a template the author wrote as text
            """)
    }

    // MARK: An exact row whose own name carries a slash

    @Test func `resolves an exact row named with a slash whole, and never by its own prefix`()
        async throws
    {
        // Round 1's finding, and the reason the routes are typed. `[cli."zen/big-pickle"]`
        // wins on the exact-name path and carries NO model — even though a
        // model-aware `[cli.zen]` sits right beside it and the string it was
        // named by contains a slash.
        let file = try configured(Self.everyShape)

        let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                    backend: "zen/big-pickle",
                                                    workspace: .unconfined)
        let spawn = try #require(control.spawns.first, "the exact row was not launched at all")

        #expect(spawn.invocation.arguments == ["whole", "summarise the release notes"], """
            the exact row's argv gained something. It declares no model mechanism at all, so any \
            extra element here was inferred from the slash in its own NAME — which would run a \
            row the user named whole against a model they never chose: \
            \(spawn.invocation.arguments)
            """)
        #expect(!spawn.invocation.arguments.contains("big-pickle"), """
            `big-pickle` was injected into a row whose name simply happens to contain it
            """)
        #expect(!id.value.isEmpty)
        await endEveryWorker([id])
    }

    @Test func `refuses an exact row named with a slash that declares a model mechanism`() async
        throws
    {
        // The mirror the design names in its own acceptance list. The route is
        // exactCLI, so the model is nil, so refusal 1 fires — and it fires
        // BECAUSE OF THE ROUTE rather than because of the string, which is the
        // whole reason the route is a value and not a re-reading of the name.
        let file = try configured("""
        [cli."a/b"]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]
        """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "a/b", workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            an exact row that needs a model launched without one — or worse, launched with `b` \
            inferred from its own name: \(control.calls)
            """)
        #expect(refusal.message.lowercased().contains("model"),
                "and the refusal does not say a model is what is missing: \(refusal.message)")
    }

    // MARK: A provider sharing a prefix with a plain CLI row

    @Test func `still admits an endpoint dispatch that shares a prefix with a plain CLI row`()
        async throws
    {
        // Refusal 2 must not fire on a PROVIDER route. `[provider.omlx]` beside
        // a `model_args`-free `[cli.omlx]` is an ordinary, working endpoint
        // dispatch and stays one — the design says so in as many words, and a
        // build that read "a CLI row exists with this prefix" as refusal 2 would
        // break every configuration that has both.
        //
        // Port 1 on the loopback, which nothing may listen on: the dispatch is
        // ADMITTED here and the request going nowhere is somebody else's suite.
        //
        // **Checked rather than assumed**, because a race here would make this
        // arm flaky rather than wrong. `Dispatcher.relayed` admits the record,
        // authorises the launch, constructs the relay and returns the identifier;
        // the connection failing settles the record afterwards and cannot reach
        // this call. The shipped `AModelIsAdmittedBeforeItsTaskTravelsTests`
        // asserts the same fact the same way. Nothing here depends on the
        // outcome of the request — only on the admission.
        let file = try configured("""
        [cli.omlx]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [provider.omlx]
        base_url = "http://127.0.0.1:1/v1"
        kind = "openai_compatible"
        """)

        do {
            let id = try await dispatcher(file).dispatch(task: "summarise the release notes",
                                                        backend: "omlx/qwen",
                                                        workspace: .unconfined)
            #expect(!id.value.isEmpty, "an admitted endpoint dispatch is named by an identifier")
        } catch {
            Issue.record("""
                an endpoint dispatch was refused because a CLI row happens to share its \
                provider's name. That row declares no model mechanism, so it makes no claim on \
                `omlx/qwen` and never did: \(error)
                """)
        }
        #expect(control.calls.isEmpty, """
            a model backend reached the process seam. There is no process image in a provider \
            row, so anything spawned here was assembled out of a name
            """)
    }

    // MARK: A model against a row this build cannot run

    @Test func `a model against an unrunnable row is refused by the row, not by what the caller typed`()
        async throws
    {
        // The third arm of the model route, and the only one nothing here
        // reaches today: the prefix names a row that IS in the user's file and
        // that this build cannot run. The refusal has to name THE ROW, because
        // the row is the line the user has to go and fix — `tools/grok` is a
        // relative spelling and the fix is in `[cli.grok]`, not in the string
        // the caller typed at it.
        //
        // A build that named the whole `grok/big-pickle` instead sends somebody
        // looking for a `[cli."grok/big-pickle"]` heading that is nowhere in
        // their file, to fix an executable that row does not declare. It also
        // reads as a different refusal entirely: `grok/big-pickle` cannot be run
        // by this build is a sentence about a backend nobody wrote.
        let file = try configured("""
        [cli.grok]
        executable = "tools/grok"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]

        [cli.plain]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """)

        // The premise, stated rather than assumed: `tools/grok` is a relative
        // spelling, refused by `ExecutableResolution` on every machine with no
        // dependence on what happens to sit on this one's path — so the reader
        // kept the NAME and built no descriptor.
        #expect(file.backends["grok"] == nil,
                "the fixture stopped being a rejected row, and there is nothing unrunnable here")
        #expect(file.unrunnableBackends["grok"] != nil, """
            nothing recorded why grok cannot run, so this dispatch resolves as a name nobody \
            wrote rather than as the row-with-a-model this test is about
            """)

        let failure = await #expect(throws: Dispatcher.Failure.self) {
            try await self.dispatcher(file).dispatch(task: "summarise the release notes",
                                                     backend: "grok/big-pickle",
                                                     workspace: .unconfined)
        }
        let refusal = try #require(failure)

        #expect(control.calls.isEmpty, """
            a row this build cannot run reached the process seam under a qualified name: \
            \(control.calls)
            """)
        #expect(refusal.message.contains("cannot be run by this build"), """
            a row sitting in the user's own file was not answered as an unrunnable row — and \
            accepting any refusal here would pass against a build that refuses it as a backend \
            that does not exist: \(refusal.message)
            """)
        #expect(refusal.message.contains("grok"), """
            the refusal does not name the row at all, so the caller is told no and nothing else: \
            \(refusal.message)
            """)
        #expect(!refusal.message.contains("grok/big-pickle"), """
            the refusal names the whole string the caller typed as the thing that cannot be run. \
            `grok/big-pickle` is a backend nobody wrote: the row is `[cli.grok]`, the model came \
            from the dispatch, and a user sent looking for the qualified heading will not find \
            one: \(refusal.message)
            """)
    }

    // MARK: The refusal that was already there

    @Test(arguments: ["plain/mo\u{0}del", "pl\u{0}ain/model", "plain/model\u{0}"])
    func `refuses a name carrying a NUL before any branch decides what it is`(
        name: String
    ) async {
        // A GUARD rather than a red, and it is pinned here because the model
        // comes OUT of this name and therefore inherits the refusal. A NUL ends
        // a C string, so an argument carrying one reaches the child truncated —
        // and a truncated model is a different model. Nothing in this slice adds
        // to it; what this test stops is somebody deleting it while moving the
        // resolution around.
        let file = try? Configuration.read(source: """
        [cli.plain]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        """)

        await #expect(throws: Dispatcher.Failure.refused(.unrepresentableArgument)) {
            try await self.dispatcher(file ?? Configuration())
                .dispatch(task: "summarise the release notes", backend: name,
                          workspace: .unconfined)
        }
        #expect(control.calls.isEmpty)
    }
}

//: @use-case:end dispatch.model.the_route_decides_whether_a_model_is_expected
