import Foundation
import Testing

@testable import CoworkKit

/// An exact ID asks Cowork about one known record. It must not be made to scan
/// unrelated history until its bounded page budget runs out.
@Suite
struct ExactIdentifierListingTests {
    @Test func `an exact id remains readable beyond the filtered scan budget`() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-exact-id-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let records = try FileSystemDispatchRecords(root: root)

        // More CANDIDATES than one filtered call may ever examine, with the
        // asked-for record last in the byte order — so a walk that spent its
        // examination on unrelated history would reach the ceiling and answer
        // with an empty page and a cursor instead of the record.
        //
        // Only the target is written; the rest are reserved directories,
        // because what has to exceed the ceiling is the number of candidates
        // and a directory is already one. Writing four thousand durable
        // records to prove a bound about the walk would buy nothing and cost
        // the suite a minute.
        let ids = (0...Listing.Bound.examinationCeiling).map { _ in DispatchID() }
        let target = try #require(ids.max { $0.value.utf8.lexicographicallyPrecedes($1.value.utf8) })
        for id in ids where id.value != target.value {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(id.value), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        try records.write(DispatchRecord(id: target, backend: "helper", task: "check",
                                         workspace: nil))

        let page = try Listing(records: records)
            .filteredPage(ListFilter(id: target.value), maxRows: 1)

        #expect(page.rows.map(\.row.id) == [target.value])
        #expect(page.nextCursor == nil)
    }
}
