import Foundation
import Testing

/// THE CALL A WORKER MAKES LAST, MADE WHILE ITS HARNESS IS WINDING DOWN.
///
/// `finish` is the tool a worker calls at the very end, which is exactly when
/// the harness around it is shutting its child servers' stdin. Measured against
/// the shipped binary on 2026-09-04, eight runs of `finish` with stdin closed
/// immediately after: **no reply in 8 of 8, and the declaration never written in
/// 7 of 8 — with the remaining one WRITTEN AND STILL UNREPLIED.** Every one
/// exited 0. `tell_parent` lost 6 of 6, so it was general to the surface rather
/// than particular to one tool.
///
/// The 1-in-8 arm is the worst of the three: identical input produced "wrote and
/// did not tell you" or "did not write and did not tell you", decided by a race,
/// so a worker could not know which had happened and neither could its parent.
///
/// The cause is in the SDK and the fix is here. `Server.start` dispatches each
/// request into a `Task { }` nothing joins, and `waitUntilCompleted()` awaits
/// only the receive loop — so draining the reader and calling `exit(0)`
/// abandoned every handler still running. `Registry` claims in as many words to
/// preserve the case of a worker that "finished and reported a moment before the
/// signal arrived"; this is that case, arriving through the front door.
@Suite
//: @use-case:dispatch.lifecycle.a_report_survives_the_harness_hanging_up
struct AChildServerAnswersBeforeItLeavesJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// What one run of the child server left behind.
    private struct Run {
        /// Everything it wrote to stdout before it went.
        let said: String
        /// Whether the call it was given actually took effect on disk.
        let recorded: Bool
        let status: Int32

        /// Whether the reply to the call arrived at all.
        func answered(id: Int) -> Bool { said.contains("\"id\":\(id)") }
    }

    /// One `cowork worker`, given one call, with **stdin closed at once**.
    ///
    /// No wait for the reply before closing, deliberately: waiting is what every
    /// other journey does and it is the case that already worked. This is the
    /// harness hanging up mid-call, which is the case that lost the work.
    private func hangingUpOn(_ call: String, run: Int,
                             recorded evidence: (URL) -> Bool) throws -> Run {
        let home = URL(fileURLWithPath: stage.path("child-\(run)-\(UUID().uuidString)"))
        let declare = home.appendingPathComponent("declare")
        let journal = home.appendingPathComponent("worker")
        for directory in [declare, journal] {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
        }

        let worker = Process()
        worker.executableURL = try coworkBinary()
        worker.arguments = ["worker"]
        // EXACTLY WHAT COWORK WRITES, spelled out rather than built from the kit:
        // the subject here is the wire, and a journey that reached inside for the
        // channel would stop being one.
        worker.environment = [
            "PATH": "/usr/bin:/bin",
            "COWORK_DECLARE_PATH": declare.appendingPathComponent("declaration.json").path,
            "COWORK_DECLARE_TOKEN": UUID().uuidString,
            "COWORK_MESSAGE_PATH": journal.appendingPathComponent("messages.jsonl").path,
        ]
        let input = Pipe(), output = Pipe()
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        try worker.run()

        let handshake = #"""
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":\#
        "2025-06-18","capabilities":{},"clientInfo":{"name":"hangup","version":"1"}}}
        """#
        let lines = [handshake, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, call]
        input.fileHandleForWriting.write(Data((lines.joined(separator: "\n") + "\n").utf8))
        // THE HANG-UP. Not a signal and not a kill: the ordinary end of a
        // harness's own process, which the server sees only as EOF on stdin.
        try input.fileHandleForWriting.close()

        // A worker that never answers must fail this journey rather than hang
        // the suite. Twenty seconds is far past anything these three tools do.
        let watchdog = Thread {
            Thread.sleep(forTimeInterval: 20)
            if worker.isRunning { worker.terminate() }
        }
        watchdog.start()

        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        worker.waitUntilExit()
        return Run(said: said, recorded: evidence(home), status: worker.terminationStatus)
    }

    private static let callID = 3

    // MARK: finish — the one a worker calls last

    @Test(arguments: 1...8)
    func `a finish the harness hung up on is both recorded and answered`(run: Int) throws {
        // ONE RAW LITERAL WITH `\#` CONTINUATIONS, never two concatenated: the
        // `"#` delimiter eats the quote before it, and the whole call then goes
        // onto the wire malformed with only cowork's parse error to say so.
        let call = #"""
        {"jsonrpc":"2.0","id":\#(Self.callID),"method":"tools/call","params":\#
        {"name":"finish","arguments":{"outcome":"succeeded","summary":"the work is done",\#
        "deliverables":[{"name":"Sources/Parser.swift","detail":"written"}]}}}
        """#
        let ending = try hangingUpOn(call, run: run) {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("declare")
                .appendingPathComponent("declaration.json").path)
        }

        #expect(ending.recorded, """
        7 of 8 runs never wrote the statement at all. A worker that called `finish` and \
        exited would be judged by its exit code, which is the silent wrong answer the \
        whole declaration channel exists to prevent.
        """)
        #expect(ending.answered(id: Self.callID), """
        and 8 of 8 got no reply. The 1-in-8 that DID write and still said nothing is the \
        worst arm: identical input, two different outcomes, and the worker cannot tell \
        which it got.
        """)
        #expect(ending.said.contains("THIS DID NOT END YOUR PROCESS"),
                "the reply is the real one, not an error the server managed to emit")
        #expect(ending.status == 0, "and it still leaves quietly: a hang-up is not a fault")
    }

    // MARK: tell_parent — the same fault, because it was never about `finish`

    @Test(arguments: 1...6)
    func `a tell_parent the harness hung up on reaches the journal and answers`(run: Int) throws {
        let call = #"""
        {"jsonrpc":"2.0","id":\#(Self.callID),"method":"tools/call","params":\#
        {"name":"tell_parent","arguments":{"level":"info","message":"half way through"}}}
        """#
        let told = try hangingUpOn(call, run: run) {
            let journal = $0.appendingPathComponent("worker")
                .appendingPathComponent("messages.jsonl")
            return ((try? String(contentsOf: journal, encoding: .utf8)) ?? "")
                .contains("half way through")
        }

        #expect(told.recorded, "6 of 6 were lost before this")
        #expect(told.answered(id: Self.callID))
        #expect(told.status == 0)
    }
}
//: @use-case:end dispatch.lifecycle.a_report_survives_the_harness_hanging_up
