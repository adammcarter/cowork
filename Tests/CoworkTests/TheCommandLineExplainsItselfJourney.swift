//: @use-case:command_line.the_command_line_explains_itself
import Foundation
import Testing

// ─────────────────────────────────────────────────────────────────────────────
//  THE COMMAND LINE EXPLAINS ITSELF
// ─────────────────────────────────────────────────────────────────────────────
//
// Until this, `cowork --help` printed nothing and `cowork monitor TOKEN` with
// the records root missing exited 64 in silence. Both were the same fault: the
// verbs were matched by a `switch` and the flags by a hand loop, and neither had
// anything to say about itself. A caller who got it wrong learned the exit code
// and nothing else.
//
// The verbs and their flags are now declared, so the same declaration that
// parses a command can describe it. What this journey pins is the CONTRACT that
// follows — help exists and is not an error; a mistake is refused by name, on
// stderr, with the usage code — and nothing about the wording, which is the
// library's and may change under it.
//

@Suite struct TheCommandLineExplainsItselfJourney {
    private struct Run {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private func cowork(_ arguments: [String]) throws -> Run {
        let process = Process()
        process.executableURL = try coworkBinary()
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return Run(status: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    /// Help is an answer, not a fault: it exits clean and names every verb, so a
    /// caller who forgot one can find it without reading source.
    @Test func `asking for help names every verb and is not an error`() throws {
        let run = try cowork(["--help"])
        #expect(run.status == 0, "help is not a usage fault: \(run.stderr)")
        for verb in ["monitor", "stdio", "serve", "worker", "connect"] {
            #expect(run.stdout.contains(verb), "help does not name `\(verb)`:\n\(run.stdout)")
        }
    }

    /// Every flag the monitor takes is described by the thing that parses it.
    @Test func `the monitor describes its own flags`() throws {
        let run = try cowork(["monitor", "--help"])
        #expect(run.status == 0, "\(run.stderr)")
        for flag in ["--records", "--session", "--for", "--every", "--include", "--emit"] {
            #expect(run.stdout.contains(flag), "monitor help does not name `\(flag)`:\n\(run.stdout)")
        }
    }

    /// A word cowork does not know is still refused by name with the usage code,
    /// never read as the bare invocation. This is the rule the `switch` kept,
    /// carried over unchanged.
    @Test func `a word cowork does not know is refused by name`() throws {
        let run = try cowork(["stdioo"])
        #expect(run.status == 64, "EX_USAGE, as before")
        #expect(run.stderr.contains("stdioo"), "the refusal names the word: \(run.stderr)")
        #expect(run.stdout.isEmpty, "nothing on the protocol stream for a command that never started")
    }

    /// A monitor command missing what it needs says so. The exit code is the one
    /// it always had; the words on stderr are what it never had.
    @Test func `a monitor missing its records root says what is missing`() throws {
        let run = try cowork(["monitor", "TOKEN"])
        #expect(run.status == 64)
        #expect(run.stderr.contains("--records"), "the refusal names the missing flag: \(run.stderr)")
    }

    /// A flag said twice is still refused rather than resolved by position, and
    /// the refusal is said out loud.
    @Test func `a monitor flag said twice is refused out loud`() throws {
        let run = try cowork(["monitor", "TOKEN", "--records", "/r", "--every", "1s", "--every", "2s"])
        #expect(run.status == 64)
        #expect(run.stderr.contains("--every"), "\(run.stderr)")
    }
}
//: @use-case:end command_line.the_command_line_explains_itself
