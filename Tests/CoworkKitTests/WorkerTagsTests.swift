import Foundation
import Testing
@testable import CoworkKit

/// Tags are ordinary worker metadata: born with the dispatch, retained in the
/// record, and available to every reader without teaching any one reader why
/// the workers were grouped.
@Suite
struct WorkerTagsTests {
    @Test func `a dispatch preserves the human tags it was given`() {
        let record = DispatchRecord(
            id: DispatchID(),
            backend: "helper",
            task: "Check the encounter fixture",
            workspace: nil,
            tags: ["Playable Encounter", "Phase A"])

        #expect(record.tags == ["Playable Encounter", "Phase A"])
    }

    @Test func `an older dispatch has no tags rather than an invented group`() {
        let record = DispatchRecord(
            id: DispatchID(),
            backend: "helper",
            task: "Check the encounter fixture",
            workspace: nil)

        #expect(record.tags.isEmpty)
    }

    @Test func `tags survive the durable record boundary`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worker-tags-durable-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = try FileSystemDispatchRecords(root: root)
        let id = DispatchID()
        try writer.write(DispatchRecord(id: id, backend: "helper", task: "Check fixture",
                                        workspace: nil,
                                        tags: ["Encounters", "Card #296"]))

        let read = try #require(try FileSystemDispatchRecords(root: root).record(id))
        #expect(read.tags == ["Encounters", "Card #296"])
    }

    @Test func `tag filtering is exact membership rather than a fuzzy title search`() throws {
        let encounter = DispatchRecord(
            id: DispatchID(),
            backend: "helper",
            task: "Fix the encounter title",
            workspace: nil,
            tags: ["Encounters", "Card #296"])
        let similarlyNamed = DispatchRecord(
            id: DispatchID(),
            backend: "helper",
            task: "Fix an Encounter title",
            workspace: nil,
            tags: ["encounters"])
        let filter = try ListFilter(tag: "Encounters")

        #expect(filter.membership(of: encounter) == .confirmed)
        #expect(filter.membership(of: similarlyNamed) == .excluded,
                "tags keep their exact spelling; filtering is not a title search or case fold")
    }

    @Test func `current tags group only live workers and count each worker once`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worker-tags-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let records = try FileSystemDispatchRecords(root: root)

        try records.write(DispatchRecord(id: DispatchID(), backend: "helper", task: "First",
                                         workspace: nil,
                                         tags: ["Encounters", "Card #296"]))
        try records.write(DispatchRecord(id: DispatchID(), backend: "helper", task: "Second",
                                         workspace: nil, tags: ["Encounters"]))
        let finished = DispatchID()
        try records.write(DispatchRecord(id: finished, backend: "helper", task: "Old work",
                                         workspace: nil, tags: ["Historical"]))
        try records.start(finished)
        try records.settle(finished, as: Verdict(state: .succeeded, strength: .exitCodeOnly))

        let page = try Listing(records: records).currentTags()

        #expect(page.rows.map(\.rendered) == [
            "tag-display: \u{2068}Card #296\u{2069}\nworkers: 1",
            "tag-display: \u{2068}Encounters\u{2069}\nworkers: 2",
        ])
        #expect(page.nextCursor == nil)
    }

    @Test func `current tags page by exact label without losing an aggregate`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("worker-tags-page-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let records = try FileSystemDispatchRecords(root: root)

        try records.write(DispatchRecord(id: DispatchID(), backend: "helper", task: "First",
                                         workspace: nil, tags: ["Cards", "Encounters"]))
        try records.write(DispatchRecord(id: DispatchID(), backend: "helper", task: "Second",
                                         workspace: nil, tags: ["Encounters", "Fixtures"]))
        let listing = Listing(records: records)

        let first = try listing.currentTags(maxRows: 1)
        #expect(first.rows.map(\.rendered) == [
            "tag-display: \u{2068}Cards\u{2069}\nworkers: 1",
        ])
        let second = try listing.currentTags(after: #require(first.nextCursor), maxRows: 1)
        #expect(second.rows.map(\.rendered) == [
            "tag-display: \u{2068}Encounters\u{2069}\nworkers: 2",
        ])
        let third = try listing.currentTags(after: #require(second.nextCursor), maxRows: 1)
        #expect(third.rows.map(\.rendered) == [
            "tag-display: \u{2068}Fixtures\u{2069}\nworkers: 1",
        ])
        #expect(third.nextCursor == nil)
    }
}
