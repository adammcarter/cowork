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
        // The case this build must throw does not exist yet, so it cannot be
        // named here. What CAN be named is the one wrong answer: a reader that
        // KNOWS `model_args` and refuses this spelling of it is not a reader
        // that has never met the key. Green's case should be spelt
        // `modelArgsNameNoModel(table:)`, beside `resumeArgsNameNoHandle` and
        // `standingArgsNameNoStandingFile`, and this expectation tightened to
        // `#expect(throws:)` against it once it exists.
        do {
            let file = try read(zen(modelArgs: modelArgs))
            Issue.record("""
                `model_args = \(modelArgs)` was accepted. Nothing in it names the model, so this \
                row would take a model at dispatch time and hand the worker a flag pointing at \
                whatever came next in the argv — the same failure `resume_args` naming no \
                {resume} is already refused for. Loaded backends: \(file.backends.keys.sorted())
                """)
        } catch {
            #expect((error as? Configuration.Invalid) != Configuration.Invalid.unknownKey(table: "cli.zen",
                                                              key: "model_args"), """
                `model_args = \(modelArgs)` was refused as a key this reader has never heard of, \
                which is what it answers TODAY for every spelling including the correct ones. \
                That refusal cannot distinguish a malformed declaration from an unbuilt feature, \
                so it establishes nothing about this clause — and the row that names the model \
                properly has to load, which is the assertion below.
                """)
            #expect(String(describing: error).contains("cli.zen"), """
                and the refusal does not name the row it is about, so nobody can find the line \
                they have to fix: \(error)
                """)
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
        do {
            let file = try read("""
            [cli.messenger]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "{model}"]

              [cli.messenger.session]
              driver = "claude_stream_json_v1"
            """)
            Issue.record("""
                a row declaring both `model_args` and a session driver was accepted. An \
                interactive dispatch to it runs through a reviewed driver that never sees this \
                row's argv, so the model a caller named would be dropped without a word. \
                Loaded backends: \(file.backends.keys.sorted())
                """)
        } catch {
            let described = String(describing: error)
            #expect((error as? Configuration.Invalid) != Configuration.Invalid.unknownKey(table: "cli.messenger",
                                                              key: "model_args"), """
                refused as a key this reader has never heard of, which it answers today whatever \
                else the row says — so nothing here is about a session block at all: \(described)
                """)
            #expect(described.contains("cli.messenger"), """
                the refusal does not name the row it is about: \(described)
                """)
            #expect(described.lowercased().contains("session"), """
                and it does not say that a session block is the other half of the collision, so \
                the row's author is told to fix the wrong line: \(described)
                """)
        }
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
        do {
            let file = try read("""
            [cli.zen]
            executable = "/bin/sh"
            args = ["run", "{task}"]
            task_delivery = "argv"
            model_args = ["-m", "opencode/{model}"]

            [provider.zen]
            base_url = "http://127.0.0.1:1/v1"
            """)
            Issue.record("""
                a provider row and a model-aware CLI row of the same name loaded together. \
                `zen/big-pickle` now means two different things and the file says which only by \
                accident of implementation — which is the silent retarget round 1 refused \
                precedence over. Backends: \(file.backends.keys.sorted()); \
                providers: \(file.providers.keys.sorted())
                """)
        } catch {
            let described = String(describing: error)
            #expect((error as? Configuration.Invalid) != Configuration.Invalid.unknownKey(table: "cli.zen",
                                                              key: "model_args"), """
                refused as a key this reader has never heard of, which it answers today whether \
                or not a provider row sits beside it — so nothing here is about a collision: \
                \(described)
                """)
            #expect(described.contains("cli.zen"), """
                the refusal does not name the CLI row, so a user has to work out for themselves \
                which two lines collided: \(described)
                """)
            #expect(described.contains("provider.zen"), """
                nor the provider row, which is the half they probably just added: \(described)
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
