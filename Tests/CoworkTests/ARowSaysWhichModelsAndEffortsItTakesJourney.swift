import Foundation
import Testing

/// A caller choosing a backend and an effort can READ which of each exist.
///
/// The gap this closes, in the owner's words: a dispatch takes `<row>/<model>`
/// and a separate `effort`, and until now `catalogue` answered `not_queried`
/// for every CLI row — two free strings and nothing saying which strings are
/// real. Now the row's own program is asked, live, through the built binary.
///
/// The answer draws one line and this journey exists to hold it. A source that
/// STRUCTURALLY identifies a model gives `model-id` — exact bytes to paste back
/// — and `model-effort` lines for what that model accepts. A source that merely
/// PRINTS gives `printed-line`, said to be the program's own words, because
/// cowork holds no rule for anybody's output format and a wrong identifier
/// sends an agent at a model that does not exist while cowork says it does.
@Suite
struct ARowSaysWhichModelsAndEffortsItTakesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A row whose program is asked for its models. `executable` is the script
    /// itself, because a models table names no program of its own — it runs the
    /// row's, which is what stops it becoming a way to run anything else.
    private func row(_ name: String, running script: String,
                     source: String, args: String = "[]") -> String {
        """
        [cli.\(name)]
        executable = "\(script)"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.\(name).models]
        source = "\(source)"
        args = \(args)

        """
    }

    private func executable(_ name: String, _ body: String) throws -> String {
        let path = stage.path("\(name)-program")
        try ("#!/bin/sh\n" + body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: path)
        return path
    }

    // MARK: A source that identifies models

    //: @use-case:catalogue.a_cli_rows_models_are_listed
    @Test func `a caller sees each model a program offers and every effort it takes`() throws {
        let program = try executable("conversing", """
            IFS= read -r first || exit 5
            case "$first" in *'"method":"initialize"'*) ;; *) exit 3 ;; esac
            printf '%s\\n' '{"id":0,"result":{}}'
            IFS= read -r second || exit 6
            case "$second" in *'"method":"model/list"'*) ;; *) exit 4 ;; esac
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5.6","isDefault":true,\
            "defaultReasoningEffort":"low","supportedReasoningEfforts":[{"reasoningEffort":"low"},\
            {"reasoningEffort":"max"}]},{"id":"pine-5.5"}]}}'
            """)
        let environment = try stage.configured(
            row("zen", running: program, source: "stdio_jsonrpc_model_list"))

        let answer = try catalogueAnswer(from: environment)
        let zen = try #require(answer.row("zen"), "\(answer.raw)")

        #expect(zen.listing == "catalogue", "\(zen.raw)")
        #expect(zen.modelIDs == ["pine-5.6", "pine-5.5"], """
        the ids are the exact bytes a caller pastes into `dispatch` as `zen/<model-id>`: \
        \(zen.raw)
        """)
        #expect(zen.modelCount == zen.modelIDs.count, """
        a count that disagreed with the lines beneath it says a list is complete when what \
        a caller can see is not: \(zen.raw)
        """)
        #expect(zen.efforts == ["low", "max"], """
        the efforts are the other half of what a dispatch needs, and without them an agent \
        invents one: \(zen.raw)
        """)
        #expect(zen.defaultEffort == "low", "\(zen.raw)")
        #expect(zen.defaultModel == "pine-5.6", """
        a bare dispatch to this row runs one of these, and which one is a fact cowork read \
        rather than picked: \(zen.raw)
        """)
    }

    //: @use-case:catalogue.a_models_accepted_efforts_are_listed_where_the_source_says
    @Test func `a model the source said nothing about is given no efforts at all`() throws {
        // `pine-5.5` above declares none. Absent means the source said nothing,
        // never that the answer is no — and a plausible set conjured beside a
        // declared one is exactly what has an agent dispatching `xhigh` at a
        // model whose program wants `max`.
        let program = try executable("quiet", """
            IFS= read -r first || exit 5
            printf '%s\\n' '{"id":0,"result":{}}'
            IFS= read -r second || exit 6
            printf '%s\\n' '{"id":1,"result":{"data":[{"id":"pine-5.5"}]}}'
            """)
        let environment = try stage.configured(
            row("zen", running: program, source: "stdio_jsonrpc_model_list"))

        let answer = try catalogueAnswer(from: environment)
        let zen = try #require(answer.row("zen"), "\(answer.raw)")
        #expect(zen.modelIDs == ["pine-5.5"], "\(zen.raw)")
        #expect(zen.efforts.isEmpty, """
        an effort nobody declared was rendered as one the model accepts: \(zen.raw)
        """)
        #expect(zen.defaultEffort == nil, "\(zen.raw)")
    }

    // MARK: A source that only prints

    @Test func `a printed listing is the program's own words and is said to be`() throws {
        let program = try executable("printing", """
            printf 'Available models:\\n  * pine-4.6 (default)\\n  - pine-4.5\\n'
            """)
        let environment = try stage.configured(
            row("zen", running: program, source: "command_output"))

        let answer = try catalogueAnswer(from: environment)
        let zen = try #require(answer.row("zen"), "\(answer.raw)")

        #expect(zen.listing == "transcribed", """
        a word of its own, so a reader is never guessing whether they hold an identifier or \
        a sentence: \(zen.raw)
        """)
        #expect(zen.printedLines == ["Available models:", "  * pine-4.6 (default)",
                                     "  - pine-4.5"], "\(zen.raw)")
        #expect(zen.printedLineCount == zen.printedLines.count, "\(zen.raw)")
        #expect(zen.modelIDs.isEmpty, """
        cowork parsed a printed listing into identifiers it holds no rule for. Three programs \
        print three shapes and guessing wrong once sends an agent at a model that does not \
        exist: \(zen.raw)
        """)
    }

    // MARK: A row nothing was asked of

    //: @use-case:catalogue.a_row_declaring_no_models_source_says_not_queried
    @Test func `a row declaring no models source still says only that cowork did not ask`() throws {
        let program = try executable("unasked", "printf 'never run for a listing\\n'")
        let environment = try stage.configured("""
            [cli.zen]
            executable = "\(program)"
            args = ["{task}"]
            task_delivery = "argv"

            """)

        let answer = try catalogueAnswer(from: environment)
        let zen = try #require(answer.row("zen"), "\(answer.raw)")
        #expect(zen.listing == "not_queried", """
        the word keeps its exact meaning: cowork did not ask, and never that the program has \
        nothing to offer: \(zen.raw)
        """)
        #expect(zen.raw.contains("model-count") == false, "\(zen.raw)")
        #expect(zen.raw.contains("printed-line") == false, "\(zen.raw)")
    }

    // MARK: A source that stops

    //: @use-case:catalogue.a_models_source_that_fails_names_the_stop
    @Test func `a source that fails names the stop in cowork's own closed word`() throws {
        let failing = try executable("failing", "printf 'pine-5\\n'; exit 7")
        let missing = stage.path("no-such-program")
        let silent = try executable("silent", "sleep 30")
        let environment = try stage.configured(
            row("ends-badly", running: failing, source: "command_output")
                + row("absent", running: missing, source: "command_output")
                + row("wedged", running: silent, source: "command_output"))

        let answer = try catalogueAnswer(from: environment)

        let ended = try #require(answer.row("ends-badly"), "\(answer.raw)")
        #expect(ended.listing == "unavailable", "\(ended.raw)")
        #expect(ended.fault == CatalogueFault.commandFailed, """
        it ran and said its own run failed, so whatever it printed is not a listing: \
        \(ended.raw)
        """)
        #expect(ended.faultValue == "exit:7", "\(ended.raw)")
        #expect(!ended.raw.contains("pine-5"), """
        cowork rendered the output of a program that disowned its own run: \(ended.raw)
        """)

        // A row whose executable never resolved is refused at LOAD, so the
        // answer is that cowork did not ask rather than that a program failed —
        // there is no program. Either way the word is cowork's own and the
        // caller can branch on it.
        let gone = try #require(answer.row("absent"), "\(answer.raw)")
        #expect(gone.listing == "not_queried" || gone.fault == CatalogueFault.notStarted,
                "\(gone.raw)")

        let wedged = try #require(answer.row("wedged"), "\(answer.raw)")
        #expect(wedged.listing == "unavailable", "\(wedged.raw)")
        #expect(wedged.fault == CatalogueFault.timeout, """
        cowork's OWN stop, said as one — a program that hangs must not hang the tool: \
        \(wedged.raw)
        """)
        #expect(CatalogueFault.every.contains(wedged.fault ?? ""), """
        the fault vocabulary is closed and this word is outside it: \(wedged.raw)
        """)
    }

    // MARK: The two kinds in one answer, beside the endpoints

    @Test func `programs and endpoints come back in one answer`() throws {
        let program = try executable("mixed", "printf 'pine-5\\n'")
        let environment = try stage.configured(
            row("zen", running: program, source: "command_output") + """
            [provider.gate]
            kind = "openai_compatible"
            base_url = "http://127.0.0.1:9"

            """)

        let answer = try catalogueAnswer(from: environment)
        #expect(answer.backends == ["gate", "zen"], """
        one call answers about both transports, in one order decided before anything was \
        contacted: \(answer.raw)
        """)
        #expect(answer.row("zen")?.listing == "transcribed", "\(answer.raw)")
        // The endpoint path is untouched: it still answers with cowork's own
        // transport word for a host that refuses.
        let gate = try #require(answer.row("gate"), "\(answer.raw)")
        #expect(gate.listing == "unavailable", "\(gate.raw)")
        #expect(CatalogueFault.every.contains(gate.fault ?? ""), "\(gate.raw)")
    }

    @Test func `narrowing to one backend runs that program and starts no other`() throws {
        let wanted = stage.path("wanted-ran")
        let other = stage.path("other-ran")
        let environment = try stage.configured(
            row("zen", running: try executable("wanted",
                                               "printf 'x' > \(wanted); printf 'pine-5\\n'"),
                source: "command_output")
                + row("other", running: try executable("other",
                                                       "printf 'x' > \(other); printf 'oak\\n'"),
                      source: "command_output"))

        let answer = try catalogueAnswer(from: environment, backend: "zen")
        #expect(answer.backends == ["zen"], "\(answer.raw)")
        #expect(FileManager.default.fileExists(atPath: wanted), """
        the backend asked about was never run: \(answer.raw)
        """)
        #expect(!FileManager.default.fileExists(atPath: other), """
        a program cowork was not asked about was started anyway. Narrowing has to narrow the \
        CONTACT and not just the answer: \(answer.raw)
        """)
    }
}

