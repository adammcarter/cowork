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

        let ids = (0...Listing.Bound.examinationBudget).map { _ in DispatchID() }
        for id in ids {
            try records.write(DispatchRecord(id: id, backend: "helper", task: "check", workspace: nil))
        }
        let target = try #require(ids.max { $0.value.utf8.lexicographicallyPrecedes($1.value.utf8) })

        let page = try Listing(records: records)
            .filteredPage(ListFilter(id: target.value), maxRows: 1)

        #expect(page.rows.map(\.row.id) == [target.value])
        #expect(page.nextCursor == nil)
    }
}
