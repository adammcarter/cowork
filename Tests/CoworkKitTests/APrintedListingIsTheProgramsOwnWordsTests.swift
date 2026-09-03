@testable import CoworkKit
import Foundation
import Testing

/// A program that PRINTS its models is reproduced, never parsed.
///
/// The decision this suite exists to pin. Three real programs on this machine
/// print three different shapes — a bulleted list, `id - description` pairs, and
/// a markdown table — and cowork holds a rule about none of them. It could have
/// let the row declare a separator or a marker to strip, and that is exactly the
/// thing `[cli.*.session]` refuses: a file that can describe how an answer is
/// read can describe an answer.
///
/// So the answer is the program's OWN LINES, said to be that. A caller pastes
/// what they read straight back into `dispatch`, and a WRONG identifier is worse
/// than none at all — `  * pine-4.6 (default)` has four plausible answers to
/// "which of these is the name", and cowork guessing wrong once has an agent
/// dispatching at a model that does not exist while cowork says it does.
@Suite
struct APrintedListingIsTheProgramsOwnWordsTests {

    /// A program that prints exactly this and exits 0.
    private func printing(_ script: String) -> ModelsSelection {
        ModelsSelection(source: .commandOutput, arguments: ["-c", script])
    }

    /// A minute, not ten seconds, and the number is about THIS MACHINE rather
    /// than about cowork: every test here spawns a real process, the suite runs
    /// them in parallel with a hundred and forty others, and a fixture that
    /// answers in milliseconds unloaded can take seconds under that. A test
    /// asserting what came back is not measuring the bound — the ones that ARE
    /// pass their own short value — so a generous default here removes a
    /// failure that would be reporting the machine's load as a defect.
    private func asked(_ selection: ModelsSelection,
                       running executable: String = "/bin/sh",
                       bytes: Int = ModelsBound.outputBytes,
                       within wait: Duration = .seconds(60)) async -> ProgramModels.Answer {
        await ProgramModels.asked(selection, running: executable, bytes: bytes, within: wait)
    }

    // MARK: The three real shapes, each reproduced and none of them parsed

    @Test func `a bulleted listing comes back as the lines the program printed`() async {
        let answer = await asked(printing("""
            printf 'You are logged in.\\n\\nAvailable models:\\n  * pine-4.6 (default)\\n  - pine-4.5\\n'
            """))
        #expect(answer == .transcript(["You are logged in.", "", "Available models:",
                                       "  * pine-4.6 (default)", "  - pine-4.5"]),
                """
                the bullets, the indentation and the blank line are the program's own and \
                stay exactly as it printed them: \(answer)
                """)
    }

    @Test func `a dashed listing is not split at the dash`() async {
        // The trap this rule avoids. `auto - Auto (default)` looks like an
        // identifier and a description either side of a separator, right up
        // until a program prints an identifier containing one.
        let answer = await asked(printing(
            "printf 'auto - Auto (default)\\ncedar-5.3-codex - Codex 5.3\\n'"))
        #expect(answer == .transcript(["auto - Auto (default)",
                                       "cedar-5.3-codex - Codex 5.3"]), "\(answer)")
    }

    @Test func `a markdown table comes back with its pipes and its prose`() async {
        let answer = await asked(printing("""
            printf 'Here is the table:\\n\\n| Model | ID |\\n|---|---|\\n| Pine 5 | `pine-5` |\\n'
            """))
        #expect(answer == .transcript(["Here is the table:", "", "| Model | ID |",
                                       "|---|---|", "| Pine 5 | `pine-5` |"]), "\(answer)")
    }

    // MARK: Zero, one, many, and the same one twice

    @Test func `a program that prints nothing has said nothing, and that is an answer`() async {
        let answer = await asked(printing("exit 0"))
        #expect(answer == .transcript([]), """
        no output is no lines — not a fault, and not one empty line: \(answer)
        """)
    }

    @Test func `one line is one line`() async {
        #expect(await asked(printing("printf 'pine-5\\n'")) == .transcript(["pine-5"]))
    }

    @Test func `many lines keep the order the program printed them in`() async {
        let answer = await asked(printing("for n in 1 2 3 4 5 6 7 8; do printf 'pine-%s\\n' $n; done"))
        #expect(answer == .transcript((1...8).map { "pine-\($0)" }), "\(answer)")
    }

    @Test func `a line printed twice is reproduced twice`() async {
        // Filtering would be cowork editing the answer it was given — the same
        // rule the endpoint path keeps about a provider listing one id twice.
        let answer = await asked(printing("printf 'pine-5\\npine-5\\n'"))
        #expect(answer == .transcript(["pine-5", "pine-5"]), "\(answer)")
    }

    // MARK: Where a line ends

    @Test func `a trailing newline terminates the last line rather than starting one`() async {
        #expect(await asked(printing("printf 'a\\nb\\n'")) == .transcript(["a", "b"]))
    }

    @Test func `output that never ends its last line still has that line`() async {
        #expect(await asked(printing("printf 'a\\nb'")) == .transcript(["a", "b"]))
    }

    @Test func `a lone newline is one empty line`() async {
        #expect(await asked(printing("printf '\\n'")) == .transcript([""]))
    }

    // MARK: Bytes cowork will not vouch for

    @Test func `a quote, a space and an escape survive into the transcript unedited`() async {
        // The transcript carries them; RENDERING is where an escape becomes
        // visible, and that is `Catalogue`'s rule rather than this one. What is
        // pinned here is that nothing was dropped or replaced on the way.
        let answer = await asked(printing(#"printf 'a "quoted" id\nid with spaces\n\033[31mred\033[0m\n'"#))
        #expect(answer == .transcript(["a \"quoted\" id", "id with spaces",
                                       "\u{1B}[31mred\u{1B}[0m"]), "\(answer)")
    }

    @Test func `output that is not valid UTF-8 is refused rather than repaired`() async {
        // `String(decoding:as:)` would substitute U+FFFD and hand back a
        // transcript that is not what the program printed. A transcript that
        // has been edited is not a transcript.
        let answer = await asked(printing(#"printf 'pine-5\n\377\376\n'"#))
        #expect(answer == .fault(.malformedBody, detail: "not_utf8"), "\(answer)")
    }

    // MARK: The bounds, and whose stop they are

    @Test func `output past the byte cap is a fault and never a shortened answer`() async {
        let answer = await asked(printing("for n in $(seq 1 400); do printf 'pine-%s\\n' $n; done"),
                                 bytes: 64)
        #expect(answer == .fault(.responseTooLarge, detail: nil), """
        a listing cut in the middle, rendered as an answer, is a caller told a model does \
        not exist: \(answer)
        """)
    }

    @Test func `output exactly at the cap is complete and not oversize`() async {
        // The boundary the byte count alone cannot answer: a channel that said
        // exactly the bound and stopped is whole, and one that said a byte more
        // is not. `printf 'ab\n'` is three bytes.
        let answer = await asked(printing(#"printf 'ab\n'"#), bytes: 3)
        #expect(answer == .transcript(["ab"]), "\(answer)")
    }

    @Test func `a program that never ends is stopped by cowork and said to be`() async {
        let clock = ContinuousClock()
        let started = clock.now
        let answer = await asked(printing("sleep 30"), within: .milliseconds(300))
        #expect(answer == .fault(.timeout, detail: nil), "\(answer)")
        #expect(clock.now < started.advanced(by: .seconds(10)), """
        the bound is what stopped this, not the test's patience
        """)
    }

    @Test func `a helper the program left running goes with it`() async throws {
        // The whole GROUP, so a child the program backgrounded cannot outlive
        // the question (ADR 022 clause 4).
        //
        // NOT A RACE. The helper waits for a file this test creates AFTER the
        // answer comes back, so a survivor has all the time it needs to write
        // the marker and a killed one can never see the trigger at all. A
        // version of this that raced a `sleep` against cowork's kill failed on
        // a loaded machine and was reporting the machine rather than the
        // containment.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let trigger = directory.appendingPathComponent("go").path
        let marker = directory.appendingPathComponent("survivor").path

        let answer = await asked(
            printing("(while [ ! -f \(trigger) ]; do sleep 0.05; done; printf 'x' > \(marker)) "
                + "& sleep 30"),
            within: .milliseconds(300))
        #expect(answer == .fault(.timeout, detail: nil), "\(answer)")

        // Only now, once cowork has finished and killed what it started.
        try "go".write(toFile: trigger, atomically: true, encoding: .utf8)
        try? await Task.sleep(for: .seconds(2))
        #expect(!FileManager.default.fileExists(atPath: marker), """
        a helper the program started outlived the bound that stopped the program: it was \
        still watching for a file two seconds after cowork said it had ended the group
        """)
    }

    // MARK: Endings that are not answers

    @Test func `a program that ends badly has not given cowork a listing`() async {
        // Even though it printed something that looks exactly like one. A
        // program that says its own run failed is not overruled by cowork.
        let answer = await asked(printing("printf 'pine-5\\n'; exit 3"))
        #expect(answer == .fault(.commandFailed, detail: "exit:3"), "\(answer)")
    }

    @Test func `a program killed by a signal says which, and not that it exited`() async {
        let answer = await asked(printing("kill -TERM $$"))
        #expect(answer == .fault(.commandFailed, detail: "signal:\(SIGTERM)"), "\(answer)")
    }

    @Test func `a program that is not there was never started`() async {
        let answer = await asked(printing("printf 'pine-5\\n'"),
                                 running: "/usr/bin/cowork-no-such-program")
        #expect(answer == .fault(.notStarted, detail: "absent"), """
        nothing ran, so this is not `command_failed`: the fix is about the file at the \
        row's pathname: \(answer)
        """)
    }

    // MARK: What the program is given

    @Test func `the program is handed the row's arguments and nothing else`() async {
        // No task, no workspace, no model, no effort, no handle. `"$@"` is
        // every argument after the script, and there are none.
        let answer = await asked(printing("printf '%s\\n' \"count=$#\""))
        #expect(answer == .transcript(["count=0"]), "\(answer)")
    }

    @Test func `the program starts with a reviewed environment and inherits nothing else`() async {
        // `ChildEnvironment.built` — the reviewed PATH and the allow-list, so a
        // variable this test's own process exports does not reach the program.
        setenv("COWORK_MODELS_TEST_LEAK", "should-not-arrive", 1)
        defer { unsetenv("COWORK_MODELS_TEST_LEAK") }
        let answer = await asked(printing(
            #"printf 'PATH=%s\nleak=%s\n' "$PATH" "${COWORK_MODELS_TEST_LEAK:-none}""#))
        #expect(answer == .transcript(["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "leak=none"]),
                "\(answer)")
    }

    @Test func `a program reading its stdin is told at once that there is none`() async {
        // This source has nothing to say, so the write end is closed
        // immediately: a program handed a stdin that never ends is a program
        // that may wait on it forever.
        let answer = await asked(printing("cat; printf 'pine-5\\n'"), within: .seconds(5))
        #expect(answer == .transcript(["pine-5"]), "\(answer)")
    }

    @Test func `a program that fills its diagnostics channel is not wedged by it`() async {
        // stderr is drained and discarded. A reader that ignored it entirely
        // would block any program that fills the pipe, and a blocked write is a
        // program that never answers.
        let answer = await asked(printing(
            "for n in $(seq 1 4000); do printf 'noise %s\\n' $n >&2; done; printf 'pine-5\\n'"),
                                 within: .seconds(10))
        #expect(answer == .transcript(["pine-5"]), "\(answer)")
    }
}
