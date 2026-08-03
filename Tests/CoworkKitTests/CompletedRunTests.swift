import CoworkKit
import Foundation
import Testing

/// Keeping what a worker said, within a budget, without lying about it.
/// ADR 020 clauses 5 and 9: no retention loss is silent, and text is not
/// corrupted to fit. The tail-not-head rule is a legacy scar — workers echo
/// their own prompt, so head-truncation showed callers their own words and
/// dropped the failure, which is at the end essentially by definition.
@Suite
struct TranscriptTests {

    @Test func `keeps short output whole`() {
        let transcript = Transcript.keeping(Data("all of it".utf8), budget: 100)

        #expect(transcript.text == "all of it")
        #expect(transcript.droppedBytes == 0)
        #expect(transcript.isComplete)
    }

    @Test func `keeps the tail when output is longer than the budget`() {
        let output = Data((String(repeating: "x", count: 50) + "THE FAILURE").utf8)

        let transcript = Transcript.keeping(output, budget: 11)

        // The end of a transcript is the useful end: a worker that echoes its
        // prompt would otherwise fill the budget with the caller's own words.
        #expect(transcript.text == "THE FAILURE")
    }

    @Test func `says so when it dropped anything`() {
        let transcript = Transcript.keeping(Data(String(repeating: "x", count: 61).utf8), budget: 11)

        #expect(transcript.droppedBytes == 50)
        #expect(!transcript.isComplete, "loss is never silent")
    }

    @Test func `says nothing was dropped when nothing was`() {
        #expect(Transcript.keeping(Data("short".utf8), budget: 100).droppedBytes == 0)
    }

    @Test func `never splits a character in half`() {
        // Four bytes each, so a byte-count budget lands mid-character.
        let output = Data("🙂🙂🙂".utf8)

        let transcript = Transcript.keeping(output, budget: 6)

        #expect(transcript.text == "🙂",
                "a budget landing mid-character keeps whole characters rather than mangling one")
        #expect(transcript.droppedBytes == 8)
    }

    @Test func `keeps output that is exactly the budget whole`() {
        let transcript = Transcript.keeping(Data("exactly ten".utf8), budget: 11)

        #expect(transcript.text == "exactly ten")
        #expect(transcript.droppedBytes == 0)
    }

    @Test func `says so when the bytes were not valid text`() {
        // A lone continuation byte: not valid UTF-8 in any position.
        let transcript = Transcript.keeping(Data([0x68, 0x69, 0xFF, 0xFE]))

        // Replacing invalid bytes without saying so is exactly the silent
        // lossiness ADR 020 clause 9 forbids.
        #expect(!transcript.isValidText)
    }

    @Test func `says the bytes were valid text when they were`() {
        #expect(Transcript.keeping(Data("plain ascii and ✂ unicode".utf8)).isValidText)
    }
}

/// What a finished child process produced. These run real processes, because a
/// real process is the subject.
@Suite
struct CompletedRunTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("completed-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func shell(_ script: String) -> Invocation {
        Invocation(executable: "/bin/sh", arguments: ["-c", script])
    }

    @Test func `reports the exit status of a command that succeeded`() throws {
        let run = try ProcessSpawner().run(shell("exit 0"), in: nil)

        #expect(run.exitStatus == 0)
    }

    @Test(arguments: [1, 2, 42, 127])
    func `reports the exit status of a command that failed`(status: Int32) throws {
        let run = try ProcessSpawner().run(shell("exit \(status)"), in: nil)

        #expect(run.exitStatus == status)
    }

    @Test func `captures what the command printed`() throws {
        let run = try ProcessSpawner().run(shell("printf 'hello from the worker'"), in: nil)

        #expect(run.standardOutput.text == "hello from the worker")
    }

    @Test func `captures standard error apart from standard output`() throws {
        let run = try ProcessSpawner().run(shell("printf 'to out'; printf 'to err' >&2"), in: nil)

        #expect(run.standardOutput.text == "to out")
        #expect(run.standardError.text == "to err",
                "the channels stay apart — ADR 020 forbids flattening them into one transcript")
    }

    @Test func `captures output from a command that failed`() throws {
        let run = try ProcessSpawner().run(shell("printf 'what went wrong' >&2; exit 3"), in: nil)

        #expect(run.exitStatus == 3)
        #expect(run.standardError.text == "what went wrong",
                "a failure that says nothing is useless — the output must survive the failure")
    }

    @Test func `waits for the command to finish before reporting`() throws {
        let marker = directory.appendingPathComponent("finished")

        let run = try ProcessSpawner().run(shell("sleep 0.3; touch \(marker.path); exit 0"), in: nil)

        #expect(run.exitStatus == 0)
        #expect(FileManager.default.fileExists(atPath: marker.path),
                "the run is over by the time it is reported, not merely started")
    }

    @Test func `keeps only the tail of output larger than the budget`() throws {
        // Deliberately far beyond a pipe buffer (64KB on Darwin). A spawner
        // that read only after the child exited would deadlock here rather
        // than merely truncating — which is the point: an implementation that
        // passes this cannot be the naive one.
        let bytes = 400_000

        let run = try ProcessSpawner()
            .run(shell("head -c \(bytes) /dev/zero | tr '\\0' 'x'; printf 'END'"), in: nil)

        #expect(run.standardOutput.text.hasSuffix("END"),
                "the tail is what is kept, and the tail is the last thing said")
        #expect(run.standardOutput.text.utf8.count == Transcript.budget)
        #expect(run.standardOutput.droppedBytes == bytes + 3 - Transcript.budget,
                "the count is exact: everything written, minus what was kept")
        #expect(run.standardOutput.isValidText)
    }

    @Test func `says so when a worker's output was not valid text`() throws {
        let run = try ProcessSpawner().run(shell("printf 'hi'; printf '\\377\\376'"), in: nil)

        #expect(!run.standardOutput.isValidText,
                "a worker emitting bytes that are not text is reported as such, not silently mangled")
    }

    @Test func `reports a command killed by a signal rather than calling it success`() throws {
        let run = try ProcessSpawner().run(shell("kill -TERM $$"), in: nil)

        #expect(run.terminatedBySignal)
        #expect(run.exitStatus != 0, "a killed worker did not succeed")
    }

    @Test func `throws rather than reporting when the command cannot start`() {
        #expect(throws: (any Error).self) {
            try ProcessSpawner().run(
                Invocation(executable: directory.path + "/absent", arguments: []), in: nil)
        }
    }

    @Test func `returns when the child exits even if a grandchild holds the pipe open`() throws {
        // The scar this pins: EOF on the pipe may never arrive, because a
        // worker's own helper can outlive it in another process group holding
        // the write end. Waiting for EOF would strand the run for the
        // grandchild's whole life.
        let run = try ProcessSpawner()
            .run(shell("(sleep 30) & printf 'parent done'; exit 0"), in: nil)

        #expect(run.exitStatus == 0)
        #expect(run.standardOutput.text.contains("parent done"))
    }

    @Test(.timeLimit(.minutes(1)))
    func `returns even when a grandchild keeps writing after the worker exits`() throws {
        // Harsher than the sleeping grandchild: this one writes forever. A
        // shutdown drain that takes "everything still readable" without a
        // bound never finishes here, and whoever waits for that thread waits
        // for a process that will not stop.
        let run = try ProcessSpawner()
            .run(shell("(while :; do printf 'noise'; done) & printf 'parent done'; exit 0"), in: nil)

        #expect(run.exitStatus == 0)
        #expect(!run.standardOutput.text.isEmpty)
    }
}
