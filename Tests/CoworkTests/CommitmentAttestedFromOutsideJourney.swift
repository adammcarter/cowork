import Foundation
import Testing

/// The journey for
/// `dispatch.durability.commitment_is_attested_from_outside_the_record`.
///
/// The row claims a record cannot vouch for its own survival, so whether one
/// reached the drive is attested by a marker BESIDE it — and that the marker's
/// absence reads as uncertainty and never as commitment. The consequence a
/// caller can see is the settlement: an answer that is written down and proven
/// reads `complete`, and the identical answer with no proof beside it reads
/// `persistence_uncertain` rather than being vouched for or thrown away.
///
/// It needs a real process because the reader under test is one that holds none
/// of the writer's memory. Inside a single process the question does not arise:
/// whoever wrote the record knows what happened to the flush, and the marker
/// exists precisely for everyone who does not.
///
/// Two outcomes are NOT proven here. That the same durability decides the
/// opposite way for a LAUNCH — refused, where an ending proceeds — needs the
/// store's flush seam, which has no route through the transport. Nor does a
/// claimant holding a stale view of a record being told so, which is a
/// generation check inside a call no caller makes. Both stay pinned in
/// `FileSystemDispatchRecordsTests`.
@Suite
struct CommitmentAttestedFromOutsideJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `a flush that succeeded is provable by a reader that holds none of the writer's memory`()
        throws
    {
        let id = try aDispatchThatFinished()

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: try environment())
        #expect(try #require(later[2]).text.contains("output: complete"),
                "a later reader can prove this survived, rather than merely seeing it")

        let stored = try #require(storedRecord(id, under: records))
        let generation = try #require(stored["generation"] as? Int)
        #expect(FileManager.default.fileExists(atPath: marker(id, generation).path),
                "the proof sits beside the record, where a reader need not open the record to find it")
    }

    @Test func `proof that is not there reads as uncertain, and the ending is still authoritative`()
        throws
    {
        let id = try aDispatchThatFinished()
        let generation = try #require(storedRecord(id, under: records)?["generation"] as? Int)

        // What a failed directory flush leaves behind: the record installed and
        // visible, and nothing beside it vouching for the bytes. The marker is
        // removed rather than prevented, because no filesystem here will refuse
        // a flush on request — and what the row is about is how ABSENT proof
        // reads, not how it came to be absent.
        try FileManager.default.removeItem(at: marker(id, generation))

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: try environment())
        let read = try #require(later[2]).text

        #expect(read.contains("output: persistence_uncertain"),
                "every error points towards uncertainty, and never towards a false claim of commitment")
        #expect(!read.contains("output: complete"),
                "and nothing vouches for survival on the strength of the record being visible")
        #expect(read.contains("state: succeeded"),
                "installed and durable stay separate answers; the ending is not withdrawn")
        #expect(spokenOnStdout(read).contains("the kettle boiled"),
                "nor is what the worker said thrown away for want of a proof")
    }

    @Test func `a proof minted for one write does not vouch for another`() throws {
        let id = try aDispatchThatFinished()
        let generation = try #require(storedRecord(id, under: records)?["generation"] as? Int)

        // The same proof, moved to name a different write of the same record.
        // Keyed by identifier alone it would still be found; keyed by generation
        // it vouches for nothing here.
        try FileManager.default.moveItem(at: marker(id, generation),
                                         to: marker(id, generation + 1))

        let later = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                            environment: try environment())
        #expect(try #require(later[2]).text.contains("output: persistence_uncertain"),
                "which bytes a proof is about is never a guess")
    }

    // MARK: -

    private func environment() throws -> [String: String] {
        try stage.configured(
            stage.backend("talker", running: try stage.script("talker",
                                                              "printf 'the kettle boiled\\n'")))
    }

    /// A dispatch that ran, finished, and settled, in a process that has since
    /// gone.
    private func aDispatchThatFinished() throws -> String {
        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "boil the kettle", "backend": "talker",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: try environment())
        #expect(try #require(ran[3]).text.contains("output: complete"),
                "it settled properly first, so what the tests below remove was really there")
        return identifier(ran[2])
    }

    /// Where commitment is attested: beside the dispatch directories, named for
    /// the identifier AND the write it vouches for.
    private func marker(_ id: String, _ generation: Int) -> URL {
        records.appendingPathComponent(".committed")
            .appendingPathComponent("\(id).\(generation)")
    }
}
