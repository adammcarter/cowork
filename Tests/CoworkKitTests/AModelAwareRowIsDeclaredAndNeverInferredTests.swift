//: @use-case:dispatch.model.a_row_is_model_aware_because_it_declares_model_args
import CoworkKit
import Foundation
import Testing

/// A row is model-aware because it DECLARES `model_args`, and every way that
/// declaration can be meaningless is refused where the line was written.
///
/// **Round 3 forced the array, and the reason is worth keeping in front of
/// whoever changes this.** v2 and v3 said a row was model-aware iff `{model}`
/// appeared in its `args`. That is a SILENT upgrade hazard rather than a loud
/// one:
///
/// ```
///   a legacy [cli.generator] whose args already contain the text {model}
///         │
///         ├── BEFORE:  generator/anything  →  refused, no such backend
///         └── AFTER:   generator/anything  →  LAUNCHES, "anything" substituted
///                                             a namespace nobody opted into
/// ```
///
/// So the model gets its own array, exactly like the workspace, the handle and
/// the standing carrier — and everything else in this file falls out of that one
/// decision. `{model}` is meaningful in `model_args` and NOWHERE else.
///
/// Three refusals live here, all at LOAD, alongside `resume_args` that names no
/// `{resume}` and `standing_args` that names no `{standing_file}` — both already
/// load-time refusals in this build, for the reason ADR 005 clause 2 gives: a
/// row whose meaning cannot be established should never reach a launch.
///
/// ```
///   model_args with no {model}          a flag pointing at nothing
///   model_args beside a [*.session]     a model with nowhere to go
///   [provider.zen] + model-aware        two complete claims on zen/big-pickle
///     [cli.zen]
/// ```
@Suite
struct AModelAwareRowIsDeclaredAndNeverInferredTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(source: text)
    }

    /// A `[cli.zen]` row that would be the user's own, with `model_args` spelt
    /// however the caller asks for.
    private func zen(modelArgs: String) -> String {
        """
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = \(modelArgs)
        """
    }

    // MARK: A declaration that names no model — clause 1 of three

    @Test(arguments: [
        #"["-m"]"#,
        #"[]"#,
        #"["--some-unrelated-flag"]"#,
        #"["-m", "opencode/big-pickle"]"#,
        #"["-m", "{modle}"]"#,
        #"["-m", "{task}"]"#,
        #"["-m", "{model-name}"]"#,
        #"["-m", "{MODEL}"]"#,
    ])
    func `refuses a model argument list that never names the model`(modelArgs: String) throws {
        // **WHICH refusal, by its case — not by substrings of its text.** The
        // first version of this test asserted only that the description held
        // "cli.zen" and "model", and every case passed against a build with none
        // of this behaviour: `Configuration.swift` throws
        // `.unknownKey(table: "cli.zen", key: "model_args")` for a key it has
        // never heard of, and that description contains both words. The single
        // biggest load-time clause in the slice was pinned by an assertion that
        // could not tell "declared and malformed" from "never heard of it".
        //
        // The second version could only rule that one answer OUT, because the
        // case it wanted did not exist yet. It exists now —
        // `modelArgsNameNoModel(table:)`, beside `resumeArgsNameNoHandle` and
        // `standingArgsNameNoStandingFile` — so this names it, and the row it is
        // about comes with it rather than being looked for in a description.
        #expect(throws: Configuration.Invalid.modelArgsNameNoModel(table: "cli.zen")) {
            try read(zen(modelArgs: modelArgs))
        }
    }

    @Test(arguments: ["model_argz", "modelargs", "model_arg"])
    func `still refuses a key that is neither this one nor anything the format has`(
        key: String
    ) throws {
        // The control that makes the expectation above mean something. Learning
        // `model_args` must not open the door to every near-miss spelling of it:
        // a misspelling is a misspelling, and clause 3 refuses it outright.
        #expect(throws: Configuration.Invalid.unknownKey(table: "cli.zen", key: key)) {
            try read("""
            [cli.zen]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            \(key) = ["-m", "{model}"]
            """)
        }
    }

    /// **The substitution is SUBSTRING substitution**, which is the whole point
    /// rather than a convenience: `["-m", "opencode/{model}"]` is what confines a
    /// caller's value behind a fixed prefix, and a whole-element rule cannot
    /// express it at all.
    ///
    /// ```
    ///   ["-m", "opencode/{model}"]     the shape the design is for
    ///   ["--model={model}"]            one argument, same mechanism
    ///   ["{model}"]                    the whole element, still ordinary
    /// ```
    @Test(arguments: [
        #"["-m", "{model}"]"#,
        #"["-m", "opencode/{model}"]"#,
        #"["--model={model}"]"#,
        #"["{model}"]"#,
        #"["--model={model}", "--tag={model}"]"#,
    ])
    func `accepts every spelling that names the model, and stops calling it unbuilt`(
        modelArgs: String
    ) throws {
        let file = try read(zen(modelArgs: modelArgs))

        #expect(file.backends["zen"] != nil, """
            a row declaring the model mechanism is exactly the shape this build now runs, and it \
            did not survive the read: \(file.unrunnableBackends)
            """)
        #expect(!file.unimplemented.contains(.key(table: "cli.zen", named: "model_args")), """
            `model_args` is still reported as a key this build has not grown into. A key this \
            build now acts on must stop being reported as unbuilt: \(file.unimplemented)
            """)
        #expect(!file.unimplemented.contains(
            .parsedButNotPerformed(table: "cli.zen", named: "model_args")), """
            and it is still reported as read-and-performed-by-nobody, which was true for exactly \
            as long as no dispatch could name a model: \(file.unimplemented)
            """)
    }

    // MARK: A model with nowhere to go — clause 2 of three

    @Test func `refuses a row that declares both a model mechanism and a session driver`() throws {
        // Read from the source rather than guessed at. `SessionSelection` is a
        // driver plus bounds and "holds no grammar, by construction rather than
        // by review" — an interactive dispatch launches through a REVIEWED
        // DRIVER, and the row's own argv arrays are not what that driver runs.
        //
        // So a model-aware row with a session block would take a model on the
        // interactive path and have nowhere to put it. Silently dropping it
        // there is the first refusal wearing a different hat, and threading it
        // into a driver is a different slice with its own review. Said plainly:
        // a messageable model-CLI worker is not built.
        //
        // **BY ITS CASE**, which its earlier spelling could not do: ruling out
        // `unknownKey` could not tell "refused for the session driver" from
        // "refused for any other reason the reader happens to have", and the row
        // name travels in the case rather than in a description somebody greps.
        #expect(throws: Configuration.Invalid.modelArgsWithSessionDriver(table: "cli.messenger")) {
            try read("""
            [cli.messenger]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "{model}"]

              [cli.messenger.session]
              driver = "claude_stream_json_v1"
            """)
        }
    }

    /// The rule above belongs to a driver that never runs the row's argv.
    /// `resume-per-turn` runs it every turn, so the model has exactly the place
    /// a one-shot dispatch gives it — and refusing the pair forbade a
    /// conversation on every row that takes a model, which, once every row did,
    /// was every row. Measured 2026-09-03: `dispatch_reply` refused everywhere.
    @Test func `reads a model aware row whose driver launches the row itself`() throws {
        let file = try read("""
        [cli.modelled]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"
        model_args = ["-m", "{model}"]
        continuation_field = "h"
        resume_args = ["--resume", "{resume}"]

          [cli.modelled.session]
          driver = "resume-per-turn"
        """)

        let row = try #require(file.backends["modelled"],
                               "the row was not read at all: \(file.unrunnableBackends)")
        #expect(row.takesModel, "the model mechanism was dropped to admit the driver")
        #expect(row.session?.driver == "resume-per-turn",
                "the driver was dropped to admit the model mechanism")
    }

    @Test func `still reads a session row that declares no model mechanism`() throws {
        // The control, and without it a build that refused every session block
        // would satisfy the test above while deleting the live-session slice.
        let file = try read("""
        [cli.messenger]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

          [cli.messenger.session]
          driver = "claude_stream_json_v1"
        """)

        #expect(file.backends["messenger"] != nil,
                "an ordinary interactive row stopped loading: \(file.unrunnableBackends)")
    }

    @Test func `still reads a model aware row beside a session table that selects no driver`()
        throws
    {
        // **THE CELL NEITHER TEST ABOVE COVERS, and the guard on the exact shape
        // of the refusal.** The one refused is a row that SELECTS A DRIVER,
        // because a reviewed driver runs the conversation and never sees this
        // row's argv. A `[cli.*.session]` table with no `driver` is the LEGACY
        // shape the format has always had — every row in the shipped
        // `examples/config.toml` has one — and it is read and acted on by
        // nothing at all.
        //
        // ```
        //   guard table["session"]?.table?["driver"] == nil     the rule as written
        //   guard table["session"] == nil                       the obvious tightening
        //         └── refuses a legal legacy row, and nothing fails
        // ```
        //
        // So the model mechanism and a driverless session table coexist, and the
        // row still loads with the model arguments its author wrote.
        let file = try read("""
        [cli.legacy]
        executable = "/bin/sh"
        args = ["exec"]
        task_delivery = "stdin_raw"
        model_args = ["-m", "{model}"]

          [cli.legacy.session]
          protocol = "mcp"
          args = ["mcp"]
        """)

        let legacy = try #require(file.backends["legacy"], """
            a model-aware row was refused for a `[cli.legacy.session]` table that selects no \
            driver. That table is the legacy shape every row in the shipped example carries, and \
            it authorises no conversation for the model to be dropped from: \
            \(file.unrunnableBackends)
            """)

        #expect(legacy.modelArguments == ["-m", "{model}"], """
            it loaded and the model mechanism did not survive with it: \(legacy.modelArguments)
            """)
        #expect(legacy.session == nil, """
            a table selecting no driver became a session selection, which would put this row on \
            the interactive path the model has nowhere to travel on: \
            \(String(describing: legacy.session))
            """)
        #expect(file.unimplemented.contains(.key(table: "cli.legacy", named: "session")), """
            and the legacy table stopped being reported as a key this build reads and acts on by \
            nothing, which is the honest thing to say about it: \(file.unimplemented)
            """)
    }

    // MARK: Two complete claims on one name — clause 3 of three

    @Test func `refuses a provider row beside a model aware CLI row of the same name`() throws {
        // `[provider.zen]` and a model-aware `[cli.zen]` both claim
        // `zen/big-pickle` COMPLETELY, and nothing in that string says which the
        // caller meant. Round 1 killed precedence in both directions with one
        // argument:
        //
        //   a user has a WORKING model-aware [cli.zen] and dispatches
        //   zen/big-pickle, later adds [provider.zen] for something unrelated,
        //   and the SAME dispatch now goes somewhere else, silently.
        //
        // Provider-first makes the CLI route permanently unreachable; CLI-first
        // retargets an already-valid endpoint dispatch. So the collision is not
        // resolved — it is refused at configuration load.
        //
        // **BY ITS CASE, carrying BOTH lines.** Ruling `unknownKey` out and
        // grepping a description for two names could not tell the collision from
        // any other refusal that happened to mention them; the case names the
        // CLI row and the provider row itself, which is what a user has to be
        // told to find the two lines that collided.
        #expect(throws: Configuration.Invalid.modelAwareRowCollidesWithProvider(
            table: "cli.zen", provider: "provider.zen")) {
            try read("""
            [cli.zen]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "opencode/{model}"]

            [provider.zen]
            base_url = "http://127.0.0.1:1/v1"
            kind = "openai_compatible"
            """)
        }
    }

    @Test func `a provider row beside a plain CLI row of the same name is not a collision`()
        throws
    {
        // The other half, and it is load-bearing: only model-awareness creates
        // the second claimant. A `model_args`-free `[cli.zen]` beside
        // `[provider.zen]` is an ordinary, working pair and must keep loading —
        // a build that refused this one would take real configurations down with
        // it, and `visibleCLIBackends` has always let both names coexist.
        let file = try read("""
        [cli.zen]
        executable = "/bin/sh"
        args = ["run", "{task}"]
        task_delivery = "argv"

        [provider.zen]
        base_url = "http://127.0.0.1:1/v1"
        kind = "openai_compatible"
        """)

        #expect(file.backends["zen"] != nil, """
            the CLI row stopped loading beside a provider of the same name, and nothing about it \
            is model-aware: \(file.unrunnableBackends)
            """)
        #expect(file.providers["zen"] != nil,
                "and the provider went with it: \(file.providers.keys.sorted())")
    }

    // MARK: A literal token is text, and always was

    @Test func `a literal model token in args is text and does not make a row model aware`()
        throws
    {
        // The hazard round 3 found, closed by the shape rather than by an escape
        // grammar. `{model}` is meaningful only inside `model_args`, a key no
        // existing config has, so a literal `{model}` in `args` is text — it
        // loads, it changes nothing, and it reaches the worker as the bytes its
        // author wrote. The DISPATCH half of this claim, that `generator/x` is
        // still refused, lives in the route suite.
        let file = try read("""
        [cli.generator]
        executable = "/bin/sh"
        args = ["--template", "{model}", "{task}"]
        task_delivery = "argv"
        """)

        let generator = try #require(file.backends["generator"], """
            a row whose args happen to contain the text {model} stopped loading. It was an \
            ordinary row before this slice and nothing about it has changed: \
            \(file.unrunnableBackends)
            """)
        #expect(generator.arguments == ["--template", "{model}", "{task}"], """
            the token was rewritten in a row that never opted into the mechanism, which is \
            exactly the silent upgrade the separate array exists to prevent
            """)
    }
}

//: @use-case:end dispatch.model.a_row_is_model_aware_because_it_declares_model_args
