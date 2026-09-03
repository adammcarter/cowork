//: @use-case:dispatch.durability.a_dispatch_directory_is_reserved_not_adopted
import Foundation
import Testing

/// The journey for
/// `dispatch.durability.a_dispatch_directory_is_reserved_not_adopted`.
///
/// The row claims each dispatch has a home created for it alone, and that a
/// directory already on disk is refused rather than taken over. The first half
/// is what a real run has to demonstrate: identifiers are minted inside cowork,
/// so nothing outside it can see whether two dispatches were kept apart except
/// by looking at what the store actually laid down.
///
/// The second half is only PARTLY reachable from out here, and saying which part
/// matters. Forcing a collision would mean choosing an identifier, and callers
/// cannot — cowork mints them and a caller can infer nothing from one. What a
/// journey can show is the consequence of reserving a directory before a record
/// exists in it: a directory with nothing recorded inside reads as a fault and
/// never as an absent dispatch, which is only true because the directory was
/// claimed first and adopted never. The refusal itself is pinned below the
/// transport, in `FileSystemDispatchRecordsTests`, where an identifier can be
/// chosen.
@Suite
struct DispatchDirectoryIsReservedJourney {
    private let stage: JourneyStage
    private let records: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
    }

    @Test func `two dispatches never share a home`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'")))

        let ran = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "first", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "second", "backend": "talker", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[4]), "timeout_seconds": 20]) },
        ], environment: environment)

        let identifiers = [2, 4].map { identifier(ran[$0]) }
        #expect(Set(identifiers).count == 2, "two dispatches, two identifiers")

        let directories = dispatchDirectories(under: records)
        #expect(Set(directories.map(\.lastPathComponent)) == Set(identifiers),
                "one directory per dispatch, named for it, and nothing else in the store")
        for id in identifiers {
            #expect(FileManager.default.fileExists(atPath: recordFile(of: id, under: records).path),
                    "each home holds its own record rather than sharing one")
            #expect(storedRecord(id, under: records)?["id"] as? String == id,
                    "and the record inside a home is the dispatch that home was made for")
        }
        #expect(storedRecord(identifiers[0], under: records)?["task"] as? String == "first")
        #expect(storedRecord(identifiers[1], under: records)?["task"] as? String == "second")
    }

    @Test func `a home reserved with nothing recorded in it is a fault, not an absence`() throws {
        let environment = try stage.configured(
            stage.backend("talker", running: try stage.script("talker", "printf 'done\\n'")))

        // The state a write that died between reserving the directory and
        // installing the record leaves behind. It is written by hand because
        // nothing can be made to die there on demand — what the row is about is
        // how it READS, which is the same either way.
        let reserved = "d_\(UUID().uuidString)"
        try FileManager.default.createDirectory(
            at: records.appendingPathComponent(reserved), withIntermediateDirectories: true)

        let read = try ask([.initialize, .initialized,
                            .call(id: 2, "dispatch_status", ["id": reserved]),
                            .call(id: 3, "dispatch_status", ["id": "d_\(UUID().uuidString)"])],
                           environment: environment)

        let halfWritten = try #require(read[2])
        #expect(halfWritten.isError)
        #expect(halfWritten.text.contains("fault"))
        #expect(halfWritten.text.contains("reserved but never recorded"),
                "a dispatch that got as far as a home is not one that never happened")

        let neverIssued = try #require(read[3])
        #expect(neverIssued.isError)
        #expect(neverIssued.text.contains("refused: no such dispatch"),
                "and an identifier nobody ever reserved is told apart from it by name")
    }
}
//: @use-case:end dispatch.durability.a_dispatch_directory_is_reserved_not_adopted
