import Foundation
import Testing

/// The rendered control line as argv, including the macOS path shape that a
/// bare-space renderer would disable.
@Suite(.serialized)
struct MonitorCommandJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private struct CommandOutcome: Sendable {
        let status: Int32
        let stdout: String
        let exitedBeforeDeadline: Bool
    }

    private func monitorLines(in rendering: String) -> [String] {
        rendering.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasPrefix("monitor: ") }
            .map(String.init)
    }

    private func runCommand(_ command: String, timeout: TimeInterval = 8) throws
        -> CommandOutcome
    {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { usleep(5_000) }
        let exited = !process.isRunning
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        let bytes = stdout.fileHandleForReading.readDataToEndOfFile()
        return CommandOutcome(status: process.terminationStatus,
                              stdout: String(decoding: bytes, as: UTF8.self),
                              exitedBeforeDeadline: exited)
    }

    /// Everything a dispatch's answer says about watching it, as raw lines.
    private func renderedDirective(_ name: String) throws -> String {
        let pids = stage.path("\(name)-pids")
        defer { stopSurvivors(processesRecorded(in: pids, within: 0.1)) }
        let script = try stage.script(name, """
        printf '%s\n' "$$" > '\(pids)'
        sleep 3
        """)
        let environment = try stage.configured(stage.backend(name, running: script))
        var rendering = ""

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "render the monitor", "backend": name,
                          "workspace": NSNull()]) },
            { replies in
                rendering = replies[2]?.text ?? ""
                return .call(id: 3, "dispatch_cancel", ["id": minted(replies, at: 2)])
            },
            { replies in .call(id: 4, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment)
        return rendering
    }

//: @use-case:monitor.the_minted_command_watches_to_the_end_by_default
    /// The minted command is the UNBOUNDED one, and it is minted with no `--for`
    /// at all.
    ///
    /// This assertion used to end `--for 60s$` and that default was the whole
    /// defect: the one command cowork hands an agent stopped watching after a
    /// minute and returned zero, which is the same answer it gives for work that
    /// succeeded. The default is now the form whose exit means something, and
    /// the clock is a thing a caller asks for.
    @Test func `the whole live command has the decided argv and no trailing text`() throws {
        #expect(canaryIsAbsent)
        defer { #expect(canaryIsAbsent) }
        // The records root `JourneyStage.configured` hands every server it
        // starts, named the same way rather than read back out of an
        // environment the helper has already thrown away.
        let records = stage.path("dispatches")
        let rendering = try renderedDirective("whole-command")

        let lines = monitorLines(in: rendering)
        let root = NSRegularExpression.escapedPattern(for: records)
        let pattern = #"^monitor: '[^'\n]+/cowork' monitor [A-Za-z0-9]{22,} --records '"#
            + root + #"'$"#
        let matchesWholeLine = lines.first.map { line in
            line.range(of: pattern, options: .regularExpression)
                == (line.startIndex..<line.endIndex)
        } ?? false
        #expect(lines.count == 1)
        #expect(matchesWholeLine, "the assertion consumes the whole line, not a prefix: \(rendering)")
    }

    /// The bounded form is NAMED beside the primary one rather than deleted.
    ///
    /// A caller that genuinely cannot block — a hook, a poll loop, anything with
    /// its own deadline — still needs it, and a form that exists but is never
    /// mentioned is a form nobody will find. It is offered on a key of its own so
    /// that the runnable line stays exactly one line: a second `monitor: ` line
    /// would be two commands where a reader expects one, and the harness that
    /// runs the minted line would silently pick whichever came first.
    @Test func `the bounded form is offered beside the unbounded one`() throws {
        #expect(canaryIsAbsent)
        defer { #expect(canaryIsAbsent) }
        let rendering = try renderedDirective("bounded-beside")
        let lines = rendering.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        #expect(monitorLines(in: rendering).count == 1, """
            exactly one line is the command to run: \(rendering)
            """)
        let offer = try #require(lines.first(where: { $0.hasPrefix("monitor-bound: ") }), """
            the bounded form must be named, or a caller that cannot block has no \
            way to discover it: \(rendering)
            """)
        #expect(offer.contains("--for"), "it must name the flag that buys it: \(offer)")
    }
//: @use-case:end monitor.the_minted_command_watches_to_the_end_by_default

    @Test func `a quoted records path containing spaces renders and runs`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("space-command-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        // It EXITS rather than sleeping to a bound. The minted command is now
        // unbounded, so what ends this run is the dispatch settling and not a
        // clock — a fixture that only slept would be measuring the harness's
        // patience against the worker's, and `exitedBeforeDeadline` would be
        // reporting that race rather than the quoting this row is about.
        let script = try stage.script("space-command", """
        printf '%s\n' "$$" > '\(pids)'
        printf 'bytes before settlement'
        sleep 1
        exit 0
        """)
        var environment = try stage.configured(stage.backend("space-command", running: script))
        let records = stage.path("records with spaces")
        environment["COWORK_RECORDS"] = records
        var renderedCommand: String?
        var outcome: CommandOutcome?

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "run the quoted monitor", "backend": "space-command",
                          "workspace": NSNull()]) },
            { replies in
                if let line = monitorLines(in: replies[2]?.text ?? "").first {
                    renderedCommand = String(line.dropFirst("monitor: ".count))
                    outcome = try? runCommand(renderedCommand ?? "", timeout: 25)
                }
                return .call(id: 3, "dispatch_wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ], environment: environment)

        #expect(renderedCommand?.contains("--records '\(records)'") == true)
        #expect(outcome?.exitedBeforeDeadline == true)
        #expect(outcome?.status == 0, "the minted command itself must be runnable")
        #expect(outcome?.stdout.isEmpty == false, "the monitor says what it is observing")
    }
}
