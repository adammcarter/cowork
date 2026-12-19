import CoworkContract
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

/// The gate's allow-list and the struct it guards, held to each other.
///
/// They were two lists in two files, and the gate fell behind by two fields:
/// `task` and `workspace` were fields a caller could set, that `dispatch_list`
/// advertised and `LedgerFilter.membership` matched on, and a request naming
/// either was refused before it was decoded — reported as a line cowork could
/// not read, which is not what was wrong with it.
struct TheShapeGateAdmitsEveryFilterFieldTests {
  /// Encoding a filter with every field set and reading the keys back is how
  /// the struct states its own shape, so a field added to `LedgerFilter` and
  /// forgotten in the gate fails here rather than in a caller's call.
  @Test func `the gate admits every field the filter carries, and no others`() throws {
    let everything = LedgerFilter(
      id: DispatchID("d_01HZX3Q5RK000000000000000D"),
      state: .succeeded,
      backend: "cursor",
      session: "crash-port",
      tag: "nightly",
      task: "Toad",
      workspace: .exact("/Users/x/repo"),
    )

    let encoded = try JSONEncoder().encode(everything)
    let fields = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])

    let carried = Set(fields.keys).sorted()
    let admitted = RegistryShape.filterFields.sorted()
    #expect(
      Set(fields.keys) == RegistryShape.filterFields,
      "carries \(carried), admits \(admitted)",
    )
  }

  /// The gate still does its job: a key no filter has is still refused, so
  /// widening it for the two that were missing did not open it to anything.
  @Test(arguments: ["nonsense", "limit", "__proto__", ""])
  func `a key the filter does not carry is still refused`(key: String) throws {
    let line = "{\"list\":{\"filter\":{\"\(key)\":\"x\"},\"limit\":4,\"request\":\"r\"}}"

    #expect(throws: (any Error).self) {
      try RegistryShape.prepare(Data(line.utf8))
    }
  }
}
