import Darwin
import Foundation

enum MonitorHarnessError: Error, CustomStringConvertible {
    case commandMissing(String)

    var description: String {
        switch self {
        case let .commandMissing(rendering):
            "the dispatch rendered no monitor command: \(rendering)"
        }
    }
}

/// One invocation of cowork's minted argv, kept alive long enough for a
/// journey to inspect it and always reaped before the journey returns.
final class MonitorProcess {
    private let process = Process()
    private let outputFile: URL
    private let outputHandle: FileHandle

    /// - Parameters:
    ///   - unbounded: strip a trailing `--for` from the minted line, whatever it
    ///     says. Harmless once the minted line no longer carries one.
    ///   - boundedTo: run under THIS bound instead of whatever was minted. The
    ///     bounded form is an opt-in a caller supplies, so a journey about it has
    ///     to be able to supply one rather than inherit a default that may not be
    ///     there. Given as the argv spelling — `"1s"`, `"0s"`.
    ///   - asking: further argv this caller supplies — `["--every", "1s"]`. The
    ///     knobs are an opt-in nothing mints, so a journey about them has to be
    ///     able to ask for one; appending here leaves every existing caller's
    ///     command byte-identical.
    init(rendering: String, writingTo outputFile: URL, unbounded: Bool = false,
         boundedTo boundArgument: String? = nil, asking: [String] = []) throws {
        guard let line = rendering.split(separator: "\n", omittingEmptySubsequences: false)
            .first(where: { $0.hasPrefix("monitor: ") })
        else { throw MonitorHarnessError.commandMissing(rendering) }

        var command = String(line.dropFirst("monitor: ".count))
        if unbounded || boundArgument != nil,
           let bound = command.range(of: #" --for [^ ]+$"#, options: .regularExpression) {
            command.removeSubrange(bound)
        }
        if let boundArgument { command += " --for \(boundArgument)" }
        for argument in asking { command += " \(argument)" }

        self.outputFile = outputFile
        FileManager.default.createFile(atPath: outputFile.path, contents: nil)
        outputHandle = try FileHandle(forWritingTo: outputFile)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "exec \(command)"]
        process.standardOutput = outputHandle
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    var isRunning: Bool { process.isRunning }

    var stdout: String {
        try? outputHandle.synchronize()
        let bytes = (try? Data(contentsOf: outputFile)) ?? Data()
        return String(decoding: bytes, as: UTF8.self)
    }

    var status: Int32? {
        guard !process.isRunning else { return nil }
        process.waitUntilExit()
        return process.terminationStatus
    }

    func waitForExit(within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning, Date() < deadline { usleep(5_000) }
        guard !process.isRunning else { return false }
        process.waitUntilExit()
        return true
    }

    func waitForOutput(within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if !stdout.isEmpty { return true }
            usleep(5_000)
        }
        return !stdout.isEmpty
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            if !waitForExit(within: 2) {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        try? outputHandle.close()
    }
}

