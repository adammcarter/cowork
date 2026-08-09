//: @use-case:dispatch.model.a_model_is_opaque_text_substituted_in_one_pass
import CoworkKit
import Foundation
import Testing

/// Every value the design lists as one that must render literally, plus the two
/// that make ORDER observable at all.
///
/// `{task}` first, deliberately: it is the one where a build that substitutes
/// into an already-substituted string hands the worker the TASK where the caller
/// named a model, and answers perfectly plausibly while doing it.
///
/// At file scope so the `@Test(arguments:)` attributes can name it without
/// qualifying a type inside its own declaration.
private let adversarialModels = [
    "{task}",
    "{model}",
    "{standing_file}",
    "{workspace}",
    "{resume}",
    "first line\nsecond line",
    "a model with spaces",
    "back\\slash",
    "$1",
    "-leading-hyphen",
    "--model=other",
    "{{model}}",
    "opencode/ling-3.0-tiny-free",
    "meta/llama-3.1-8b-instruct",
    "Qwen3.6 35B A3B 8bit",
]

/// The two deliveries `Invocation` can carry a task with, and the reason every
/// rule below is asked of both.
private let everyDelivery = ["argv", "stdin_raw"]

/// Rendering is ONE PASS over an immutable template, and the model that comes
/// out the other end is whatever bytes the caller sent.
///
/// Round 1's sharpest finding, and it is about a hazard this slice CREATES
/// rather than one it inherits. `{standing_file}` is already substring-
/// substituted and `{model}` must be too — `["-m", "opencode/{model}"]` is the
/// entire point and a whole-element token cannot express it. Substring
/// substitution cannot endanger the argv array (replacing bytes inside one
/// element cannot produce a second element), but it does make substitution
/// ORDER observable:
///
/// ```
///   args = ["{model}"]        and a caller dispatches the model  {task}
///         │
///         ├─ model substituted first  → the element IS now "{task}"
///         └─ task pass runs next      → the worker gets the TASK, not the model
/// ```
///
/// So the contract is: **each declared argument is split once into literal and
/// token segments, and rendered from that immutable template. A value inserted
/// for one token is opaque — never re-scanned, never recursively expanded, never
/// able to become another token. One declared argument always yields exactly one
/// argv element.**
///
/// **And the second half is where a plausible implementation quietly fails.**
/// Read from the source: `Invocation.building` substitutes `{task}` INSIDE the
/// delivery switch, and the `stdin_raw` branch takes the argv exactly as declared
/// — "the task has already been delivered, and substituting it here too would
/// send it twice". Codex is a `stdin_raw` row. A `{model}` substituted in the
/// argv branch is therefore silently skipped for exactly the backend the user
/// most wants this for, so every rule below is asserted for BOTH deliveries.
///
/// The subject is the argv a spawn was asked for, which is why this suite reads
/// the process seam's ledger rather than a return value: what a worker is
/// started WITH is the whole of the decision.
@Suite
struct AModelIsOpaqueTextRenderedInOnePassTests {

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

    /// The argv one dispatch actually asked the seam for.
    private func argv(dispatching model: String, to toml: String,
                      task: String = "summarise the release notes",
                      workspace: Workspace = .unconfined) async throws -> [String] {
        let file = try configured(toml)
        let id = try await dispatcher(file).dispatch(task: task, backend: model,
                                                     workspace: workspace)
        let spawn = try #require(control.spawns.first, """
            nothing was launched for `\(model)`, so there is no argv to be about
            """)
        await endEveryWorker([id])
        return spawn.invocation.arguments
    }

    /// The row every substitution test uses, in the delivery it is asked for.
    /// One `{model}` in one argument, so the rendered element IS the model and
    /// any transformation is visible byte for byte.
    private func harness(delivery: String) -> String {
        """
        [cli.harness]
        executable = "/bin/sh"
        args = \(delivery == "argv" ? #"["run", "{task}"]"# : #"["run"]"#)
        task_delivery = "\(delivery)"
        model_args = ["-m", "{model}"]
        """
    }

    // MARK: The adversarial values the design names

    @Test(arguments: everyDelivery, adversarialModels)
    func `carries the model to the worker byte for byte, whichever way the task travels`(
        delivery: String, model: String
    ) async throws {
        let arguments = try await argv(dispatching: "harness/\(model)",
                                       to: harness(delivery: delivery))

        #expect(arguments.contains("-m"), """
            the model flag never reached the argv at all, so nothing was substituted: \(arguments)
            """)
        #expect(arguments.last == model, """
            the model did not arrive as the bytes the caller named. A value inserted for one \
            token is OPAQUE — never re-scanned, never expanded, never able to become another \
            token — and `\(model)` came out as `\(arguments.last ?? "«nothing»")`: \(arguments)
            """)
        #expect(arguments.count == (delivery == "argv" ? 4 : 3), """
            one declared argument yields exactly one argv element, and the count moved. A model \
            that added or removed a boundary is a model that changed the command: \(arguments)
            """)
    }

    @Test(arguments: everyDelivery)
    func `substitutes the model for a row whose task travels either way`(delivery: String) async
        throws
    {
        // The stdin_raw arm is the one a naive implementation fails, and it
        // fails SILENTLY: the row loads, the dispatch is admitted, the worker
        // runs, and the model flag reaches it with `{model}` still in it. Codex
        // is a stdin_raw row and is one of the three the user asked for.
        let arguments = try await argv(dispatching: "harness/big-pickle",
                                       to: harness(delivery: delivery))

        #expect(arguments.contains("big-pickle"), """
            the model named at dispatch time is not in the argv for `\(delivery)` delivery: \
            \(arguments)
            """)
        #expect(!arguments.contains("{model}"), """
            the token reached the worker verbatim for `\(delivery)` delivery. Model substitution \
            belongs OUTSIDE the delivery switch — the stdin_raw branch takes argv exactly as \
            declared, so a build that substituted where `{task}` is substituted skips it here: \
            \(arguments)
            """)
    }

    // MARK: Where the model goes in the argument, and how often

    @Test func `substitutes the model inside an argument rather than only as a whole one`() async
        throws
    {
        // The mechanism the design is FOR: `["-m", "opencode/{model}"]` is what
        // confines a caller's value behind a fixed prefix, and a whole-element
        // rule cannot express it. That confinement is the row author's choice
        // and never cowork's guarantee, which is exactly why the prefix has to
        // survive intact.
        let arguments = try await argv(dispatching: "harness/big-pickle", to: """
        [cli.harness]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "opencode/{model}"]
        """)

        #expect(arguments.last == "opencode/big-pickle", """
            the prefix the row author wrote did not survive, or the token was not substituted \
            inside the argument at all: \(arguments)
            """)
    }

    @Test func `substitutes every occurrence, in one argument and in several`() async throws {
        // Round 2 asked for this in as many words. A row spelt
        // `["--model={model}", "--tag={model}"]` is doing something ordinary,
        // and so is one that names the token twice inside a single argument —
        // every occurrence is substituted, not the first.
        let arguments = try await argv(dispatching: "harness/big-pickle", to: """
        [cli.harness]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["--model={model}", "--tag={model}", "--pair={model}:{model}"]
        """)

        #expect(arguments.suffix(3) == ["--model=big-pickle", "--tag=big-pickle",
                                        "--pair=big-pickle:big-pickle"], """
            a token appearing twice must be substituted twice — every occurrence, in every \
            argument that names it: \(arguments)
            """)
    }

    @Test func `leaves a token this build does not know as the text it is`() async throws {
        // `{mdoel}` is not syntax; it is text, and it reaches the worker as text.
        // Cowork does not guess at a misspelling, because guessing is how a row
        // silently stops meaning what it says — and the guess would be wrong in
        // the one direction nobody could see, since the worker would receive a
        // model it was never told about.
        let arguments = try await argv(dispatching: "harness/big-pickle", to: """
        [cli.harness]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}", "--note={mdoel}", "--also={standing_file}"]
        """)

        #expect(arguments.contains("--note={mdoel}"), """
            a misspelt token was interpreted rather than carried: \(arguments)
            """)
        #expect(arguments.contains("--also={standing_file}"), """
            a token belonging to ANOTHER surface was substituted inside `model_args`. `{model}` \
            is meaningful here and nowhere else, and every other token is text here for the same \
            reason: \(arguments)
            """)
    }

    // MARK: `{model}` is meaningful in one array and text in every other

    @Test func `substitutes the model only in the array that declares the mechanism`() async
        throws
    {
        // The design says it in as many words: `{model}` is meaningful in
        // `model_args` and NOWHERE else — not in `args`, `workspace_args`,
        // `resume_args`, `standing_args` or `standing_file`. That is what makes
        // the round-3 hazard impossible rather than merely unlikely: a legacy
        // row whose `args` already contain the literal text is not model-aware,
        // and the token its author wrote reaches the worker as text.
        //
        // Both surfaces in ONE dispatch, so a build that substituted everywhere
        // fails here rather than passing two tests that each look at one array.
        let arguments = try await argv(dispatching: "harness/big-pickle", to: """
        [cli.harness]
        executable = "/bin/sh"
        args = ["run", "--template={model}", "{task}"]
        task_delivery = "argv"
        workspace_args = ["--cwd", "{workspace}", "--label={model}"]
        model_args = ["-m", "{model}"]
        """, workspace: .granted(path: "/anywhere"))

        #expect(arguments.contains("--template={model}"), """
            the token in `args` was substituted. A row that merely mentions the text never opted \
            into the mechanism, and rewriting it is the silent upgrade the separate array exists \
            to prevent: \(arguments)
            """)
        #expect(arguments.contains("--label={model}"), """
            the token in `workspace_args` was substituted: \(arguments)
            """)
        #expect(arguments.contains("-m") && arguments.contains("big-pickle"), """
            and the array that DOES declare the mechanism did not get its value, so this build \
            substitutes in the wrong places and not the right one: \(arguments)
            """)
    }

    @Test(arguments: ["resume_args", "standing_args"])
    func `keeps the model token verbatim in the arrays it is not meaningful in`(
        key: String
    ) throws {
        // `resume_args` and `standing_args` append only when there is a handle
        // or a carrier to name, so a plain dispatch never renders them — which
        // is why they are checked at the descriptor instead. The claim is the
        // same one: the token is TEXT here, and it is still text after the
        // reader has learned what `{model}` means somewhere else.
        let required = key == "resume_args" ? "{resume}" : "{standing_file}"
        let file = try configured("""
        [cli.harness]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]
        continuation_field = "session_id"
        standing_file = "{workspace}/.cowork-standing.md"
        \(key) = ["--flag", "\(required)", "--note={model}"]
        """)
        let harness = try #require(file.backends["harness"])
        let declared = key == "resume_args" ? harness.resumeArguments : harness.standingArguments

        #expect(declared.contains("--note={model}"), """
            the reader rewrote a `{model}` in `\(key)` while loading the file, so the row no \
            longer says what its author wrote: \(declared)
            """)
        #expect(declared.contains(required), """
            and the token that IS meaningful in `\(key)` did not survive either: \(declared)
            """)
    }

    // MARK: The order the arrays append in

    @Test func `keeps the declared arrays contiguous and after the row's own arguments`() async
        throws
    {
        // This asserts two things about ordering:
        //
        //   · `args` comes first, which is what puts the model flag AFTER a
        //     positional task — MEASURED against real opencode on 2026-08-09,
        //     `opencode run "What is 17*23?" -m opencode/ling-3.0-tiny-free`
        //     answered 391, so a flag after the positional is accepted.
        //   · each conditional array arrives WHOLE and in its declared order,
        //     because ordering is observable to a real agent and two builds that
        //     interleaved differently would be two products.
        //
        // **The comment that stood here said the design left the SLOT open. That
        // was true of v4 and is false of v6**, which decides it in as many words:
        // `model_args` goes FIRST of the conditionals, because the model selects
        // WHICH WORKER RUNS where the other three qualify a run whose model is
        // already chosen. Adjacency cannot tell that apart from `model_args`
        // last, so the slot is pinned by whole-argv equality in
        // `TheModelArgumentsComeFirstOfTheConditionalArraysTests` and what stays
        // here is the claim this test can actually make: nothing interleaves.
        let arguments = try await argv(dispatching: "harness/big-pickle", to: """
        [cli.harness]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        workspace_args = ["--cwd", "{workspace}"]
        model_args = ["-m", "{model}"]
        """, task: "summarise the release notes", workspace: .granted(path: "/anywhere"))

        #expect(arguments.count == 6, """
            two declared arrays of two elements each, on top of two arguments — six, and any \
            other number means something was dropped, duplicated or split: \(arguments)
            """)
        #expect(arguments.prefix(2) == ["run", "summarise the release notes"], """
            the row's own `args` are no longer first, which moves the model flag relative to the \
            positional task the measurement was taken against: \(arguments)
            """)
        #expect(adjacent(["-m", "big-pickle"], in: arguments), """
            the model arguments did not arrive whole and in order: \(arguments)
            """)
        #expect(adjacent(["--cwd", "/canonical/granted"], in: arguments), """
            the workspace arguments were split by the model's: \(arguments)
            """)
    }

    /// Whether these elements appear consecutively, in this order.
    private func adjacent(_ run: [String], in arguments: [String]) -> Bool {
        guard run.count <= arguments.count else { return false }
        for start in 0...(arguments.count - run.count) {
            if Array(arguments[start..<(start + run.count)]) == run { return true }
        }
        return false
    }

    // MARK: The task is still the task

    @Test func `never lets a model become the task or the task become the model`() async throws {
        // Both directions of the order hazard in one assertion. The caller named
        // a model whose bytes are `{task}` and a task whose bytes are `{model}`,
        // and each must arrive where it was sent: an immutable template renders
        // once from segments, so neither inserted value is ever re-scanned.
        let arguments = try await argv(dispatching: "harness/{task}",
                                       to: harness(delivery: "argv"),
                                       task: "{model}")

        #expect(arguments == ["run", "{model}", "-m", "{task}"], """
            an inserted value was re-scanned. The task must arrive as `{model}` and the model as \
            `{task}`, however uncomfortable that reads — cowork substitutes what it is given and \
            nothing it produced: \(arguments)
            """)
    }
}

//: @use-case:end dispatch.model.a_model_is_opaque_text_substituted_in_one_pass
