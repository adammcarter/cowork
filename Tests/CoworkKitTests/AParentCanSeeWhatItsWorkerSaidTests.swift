@testable import CoworkKit
import Foundation
import Testing

/// WHERE A WORKER'S OWN WORDS LIVE, and why it is not where the declaration
/// lives.
///
/// `2c8f0a4` put `messages.jsonl` inside the declaration directory and said
/// why: a detached run's messages should travel with its statement rather than
/// sit in a temporary directory named after a pid that has gone. The place was
/// right and the DIRECTORY was wrong, and one day of use is what showed it —
/// `Dispatcher.swift:1717` removes the declaration channel the moment the run
/// settles, so the ordinary shape of a dispatch
///
/// ```
///   dispatch → wait → the worker ends → status
/// ```
///
/// reads a directory that has just been deleted, and every `tell_parent` a
/// worker made is gone at exactly the moment its parent goes looking. A message
/// nobody can see is worse than no message at all, because the worker believes
/// it has communicated.
///
/// So the journal moves one directory sideways, to `<records root>/<id>/worker`.
/// The declaration is still evidence for one run and is still removed with it;
/// the journal is the dispatch's own record of what its worker said, and it
/// outlives the run for the same reason the transcript does.
@Suite
struct AParentCanSeeWhatItsWorkerSaidTests {
    private let root: URL
    private let id = DispatchID(value: "d-journal")

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worker-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: Found from the root and the identifier, by anybody

    @Test func `a journal is found from the records root and the identifier alone`() {
        // ONE SPELLING. A writer naming one path while a reader looked for a
        // slightly different one is a journal nobody can find, which is the
        // same defect as no journal at all.
        #expect(WorkerJournal.of(id, under: root).directory.path
            == root.appendingPathComponent(id.value).appendingPathComponent("worker").path)
    }

    @Test func `a reader needs no secret, because reading is not speaking`() throws {
        let journal = WorkerJournal.of(id, under: root)
        try journal.make()
        try journal.append(WorkerMessage(level: .info, text: "half way"))

        // The token establishes that a statement is THIS dispatch's. Nothing
        // about reading one back needs it, and a reader that had to hold the
        // secret would be a second place for it to leak.
        #expect(WorkerJournal.of(id, under: root).messages().map(\.text) == ["half way"])
    }

    // MARK: It outlives the run, which is the whole point

    @Test func `what a worker said survives the declaration being taken away`() throws {
        // The declaration lives where it always did — a temporary directory
        // for an attached run — and only the journal is given a durable home.
        let channel = try #require(
            DeclarationChannel.made(journal: WorkerJournal.of(id, under: root)))
        try channel.send(WorkerMessage(level: .warn, text: "the config looked odd"),
                         token: channel.token)

        channel.remove()

        // The declaration is gone, because a statement left behind is one a
        // later dispatch could read as its own.
        #expect(!FileManager.default.fileExists(atPath: channel.directory.path))
        // The journal is not, because the parent reads it AFTER the ending.
        #expect(WorkerJournal.of(id, under: root).messages().map(\.text)
            == ["the config looked odd"])
    }

    @Test func `a channel with nowhere durable to put a journal keeps it in its own directory`()
        throws
    {
        // A run with no records root — an in-memory store, a test — has nowhere
        // a later reader could look anyway, so the journal goes with the
        // declaration and is removed with it. Litter in the temporary directory
        // would be bytes nobody can ever read.
        let channel = try #require(DeclarationChannel.made())
        #expect(channel.journal.directory.path == channel.directory.path)
        channel.remove()
        #expect(!FileManager.default.fileExists(atPath: channel.journal.directory.path))
    }

    @Test func `a worker is told where its journal is, whichever directory that is`() throws {
        let channel = try #require(
            DeclarationChannel.made(journal: WorkerJournal.of(id, under: root)))
        let given = channel.environment
        #expect(given["COWORK_MESSAGE_PATH"] == channel.journal.messageFile.path)
        #expect(given["COWORK_ASK_PATH"] == channel.journal.questionFile.path)
        #expect(given["COWORK_ANSWER_PATH"] == channel.journal.answerFile.path)
        // All three under the dispatch's own durable directory, not the
        // declaration's.
        #expect(given["COWORK_MESSAGE_PATH"]?
            .hasPrefix(WorkerJournal.of(id, under: root).directory.path) == true)
    }
}
