@testable import CoworkKit
import Foundation
import Testing

/// What a worker can say to its parent WITHOUT stopping.
///
/// The declaration channel beside this one answers a different question: why a
/// worker stopped. It is one statement per dispatch, written once, read after
/// the worker has gone — and that shape is deliberate, because a statement that
/// could be replaced is a statement a reader cannot trust it has all of.
///
/// A worker that is still working needs the opposite: many statements, appended
/// as it goes, readable while it runs. So this is a journal rather than a
/// statement, exactly as `turns.jsonl` is for the same reason, and it lives in
/// the same directory so a detached run's messages travel with its declaration
/// rather than in a temporary directory named after a pid that has gone.
@Suite
struct AWorkerCanSpeakWhileItWorksTests {
    private let home: URL
    private let channel: DeclarationChannel

    init() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("worker-messages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        channel = try #require(DeclarationChannel.made(under: home))
    }

    // MARK: A message crosses, whole

    @Test func `a message a worker sent is read back with its level and its words`() throws {
        try channel.send(WorkerMessage(level: .info, text: "found the fault, fixing it"),
                         token: channel.token)

        let read = channel.messages()
        #expect(read.count == 1)
        #expect(read.first?.level == .info)
        #expect(read.first?.text == "found the fault, fixing it")
    }

    @Test func `messages are read in the order they were sent`() throws {
        for word in ["first", "second", "third"] {
            try channel.send(WorkerMessage(level: .info, text: word), token: channel.token)
        }
        #expect(channel.messages().map(\.text) == ["first", "second", "third"])
    }

    @Test(arguments: WorkerMessage.Level.allCases)
    func `every level a worker may use survives the crossing`(level: WorkerMessage.Level) throws {
        try channel.send(WorkerMessage(level: level, text: "a thing happened"),
                         token: channel.token)
        #expect(channel.messages().first?.level == level)
    }

    @Test func `a channel nobody has written to has nothing to say`() {
        #expect(channel.messages().isEmpty)
    }

    // MARK: Only this dispatch's worker may speak

    @Test func `a message carrying another dispatch's token is refused`() throws {
        #expect(throws: DeclarationChannel.Refused.self) {
            try channel.send(WorkerMessage(level: .error, text: "I speak for another dispatch"),
                             token: "somebody-else's-secret")
        }
        // REFUSED MEANS NOT WRITTEN. A refusal that still appended would put a
        // stranger's words in this dispatch's record, which is the whole of what
        // the token is for.
        #expect(channel.messages().isEmpty)
    }

    // MARK: The bounds, which are the worker's to hit and cowork's to survive

    @Test func `a message past the field bound is refused rather than carried`() throws {
        let vast = String(repeating: "x", count: DeclarationChannel.maximumFieldBytes + 1)
        #expect(throws: DeclarationChannel.Refused.self) {
            try channel.send(WorkerMessage(level: .info, text: vast), token: channel.token)
        }
        #expect(channel.messages().isEmpty)
    }

    @Test func `a worker that will not stop talking is cut off at a stated count`() throws {
        for index in 0...DeclarationChannel.maximumMessages {
            try? channel.send(WorkerMessage(level: .info, text: "message \(index)"),
                              token: channel.token)
        }
        // The bound holds what was said FIRST. A journal that dropped the
        // earliest messages to make room would lose the one that explained why
        // the rest happened.
        #expect(channel.messages().count == DeclarationChannel.maximumMessages)
        #expect(channel.messages().first?.text == "message 0")
    }

    @Test func `the message past the count is refused by name`() throws {
        for index in 0..<DeclarationChannel.maximumMessages {
            try channel.send(WorkerMessage(level: .info, text: "message \(index)"),
                             token: channel.token)
        }
        #expect(throws: DeclarationChannel.Refused.tooMany) {
            try channel.send(WorkerMessage(level: .info, text: "one too many"),
                             token: channel.token)
        }
    }

    // MARK: A line cowork cannot read is skipped, never fatal

    @Test func `a corrupt line does not take the readable ones with it`() throws {
        try channel.send(WorkerMessage(level: .info, text: "before"), token: channel.token)
        let handle = try FileHandle(forWritingTo: channel.messageFile)
        handle.seekToEndOfFile()
        handle.write(Data("{this is not json\n".utf8))
        try handle.close()
        try channel.send(WorkerMessage(level: .warn, text: "after"), token: channel.token)

        // A worker's journal is bytes a worker wrote, so a damaged line is a
        // thing that happens rather than a fault to report. What must never
        // happen is losing the messages either side of it.
        #expect(channel.messages().map(\.text) == ["before", "after"])
    }

    // MARK: Where it lives, and what the worker is told about it

    @Test func `the journal sits beside the declaration, so a detached run carries it`() {
        #expect(channel.messageFile.deletingLastPathComponent().path == channel.directory.path)
        #expect(channel.directory.path.hasPrefix(home.path))
    }

    @Test func `a worker is told where to write and with what secret`() {
        let given = channel.environment
        #expect(given["COWORK_MESSAGE_PATH"] == channel.messageFile.path)
        // The SAME secret the declaration uses. A second token would be a second
        // thing to leak and a second thing to check, for one trust question.
        #expect(given["COWORK_DECLARE_TOKEN"] == channel.token)
    }
}
