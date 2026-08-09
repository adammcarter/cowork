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

    @Test func `the whole live command has the decided argv and no trailing text`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("whole-command-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        let script = try stage.script("whole-command", """
        printf '%s\n' "$$" > '\(pids)'
        sleep 3
        """)
        let environment = try stage.configured(stage.backend("whole-command", running: script))
        let records = try #require(environment["COWORK_RECORDS"])
        var rendering = ""

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "render the monitor", "backend": "whole-command",
                          "workspace": NSNull()]) },
            { replies in
                rendering = replies[2]?.text ?? ""
                return .call(id: 3, "cancel", ["id": minted(replies, at: 2)])
            },
            { replies in .call(id: 4, "wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment)

        let lines = monitorLines(in: rendering)
        let root = NSRegularExpression.escapedPattern(for: records)
        let pattern = #"^monitor: '[^'\n]+/cowork' monitor [A-Za-z0-9]{22,} --records '"#
            + root + #"' --for 60s$"#
        let matchesWholeLine = lines.first.map { line in
            line.range(of: pattern, options: .regularExpression)
                == (line.startIndex..<line.endIndex)
        } ?? false
        #expect(lines.count == 1)
        #expect(matchesWholeLine, "the assertion consumes the whole line, not a prefix: \(rendering)")
    }

    @Test func `a quoted records path containing spaces renders and runs`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("space-command-pids")
        defer {
            stopSurvivors(processesRecorded(in: pids, within: 0.1))
            #expect(canaryIsAbsent)
        }
        let script = try stage.script("space-command", """
        printf '%s\n' "$$" > '\(pids)'
        printf 'bytes before settlement'
        sleep 2
        """)
        var environment = try stage.configured(stage.backend("space-command", running: script))
        let records = stage.path("records with spaces")
        environment["COWORK_RECORDS"] = records
        var renderedCommand: String?
        var outcome: CommandOutcome?

        _ = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch",
                         ["task": "run the quoted monitor", "backend": "space-command",
                          "workspace": NSNull()]) },
            { replies in
                if let line = monitorLines(in: replies[2]?.text ?? "").first {
                    renderedCommand = String(line.dropFirst("monitor: ".count))
                    outcome = try? runCommand(renderedCommand ?? "")
                }
                return .call(id: 3, "wait",
                             ["id": minted(replies, at: 2), "timeout_seconds": 30])
            },
        ], environment: environment)

        #expect(renderedCommand?.contains("--records '\(records)'") == true)
        #expect(outcome?.exitedBeforeDeadline == true)
        #expect(outcome?.status == 0, "the minted command itself must be runnable")
        #expect(outcome?.stdout.isEmpty == false, "the monitor says what it is observing")
    }
}
