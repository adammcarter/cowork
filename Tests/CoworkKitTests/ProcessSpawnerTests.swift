import CoworkKit
import Foundation
import Testing

/// Where the decision becomes a process. These are the only tests that need a
/// real child, so they are the only ones that pay for one.
@Suite
struct ProcessSpawnerTests {
    private let directory: URL
    private let received: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("spawner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        received = directory.appendingPathComponent("received")
    }

    @Test func `runs the command and puts the task on its stdin`() throws {
        try ProcessSpawner().run(
            Invocation(executable: "/bin/sh", arguments: ["-c", "cat > \(received.path)"],
                       stdin: Data("the task, verbatim".utf8)), in: nil)

        #expect(contentsOfReceived(within: .seconds(5)) == "the task, verbatim")
    }

    @Test func `throws when the command is not there to run`() {
        #expect(throws: (any Error).self) {
            try ProcessSpawner().run(
                Invocation(executable: "\(directory.path)/absent", arguments: [],
                           stdin: Data("work".utf8)), in: nil)
        }
    }

    // MARK: What the child is born with — ADR 006, ADR 022

    @Test func `spawns the child with exactly the declared handles and a clean signal mask`() { unimplemented() }

    @Test func `builds the child environment explicitly, inheriting nothing wholesale`() throws {
        // The unit test above decides the allow-list; this proves it actually
        // reaches a real child. Both are needed: one is the rule, the other is
        // whether the spawn honours it.
        setenv("COWORK_TEST_LEAK", "a variable no row declared", 1)
        defer { unsetenv("COWORK_TEST_LEAK") }

        let run = try ProcessSpawner().run(
            Invocation(executable: "/bin/sh", arguments: ["-c", "env"],
                       environment: ["OPENCODE_MODEL": "omlx/Ornith-1.0-9B-4bit"]),
            in: nil)
        let child = run.standardOutput.text

        #expect(child.contains("OPENCODE_MODEL=omlx/Ornith-1.0-9B-4bit"),
                "what the row declared arrives")
        #expect(!child.contains("COWORK_TEST_LEAK"),
                "and what nobody declared does not, however cowork's own process was started")
        #expect(child.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"),
                "the reviewed PATH, not the one this test process inherited")
    }

    // MARK: Delivering the task down the pipe

    @Test func `never reports success for a partly delivered task`() { unimplemented() }

    @Test func `fails only the dispatch whose oversized task went unread`() { unimplemented() }

    @Test func `catches a workspace swapped after resolution`() { unimplemented() }

    private func contentsOfReceived(within timeout: Duration) -> String? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let contents = try? String(contentsOf: received, encoding: .utf8), !contents.isEmpty {
                return contents
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return nil
    }
}
