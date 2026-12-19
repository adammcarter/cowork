import CoworkContract
import Foundation

/// Counts are nonnegative exact JSON integers. Reject hostile persisted values
/// before use, and check arithmetic even when both operands passed validation.
struct OutputLedger: Codable, Equatable {
  static let maximumCount = (1 << 53) - 1
  var dropped: [String: Int] = [:]
  var writer: OutputWriter?
  var redactions: [String: Int]?
  var generation: String?
  var flushed: [String: Bool]?
  var sealedAt: Date?
  var sealedBytes: Int?
  var endings: [String: String]?
  var purgedAt: Date?
  var purgeReason: String?

  func validate(_ id: DispatchID) throws(OutputStoreFailure) {
    var counts = Array(dropped.values) + Array((redactions ?? [:]).values)
    if let sealedBytes {
      counts.append(sealedBytes)
    }
    for count in counts {
      guard (0 ... Self.maximumCount).contains(count) else {
        throw .unreadable(id, "corrupt output ledger byte count")
      }
    }
  }

  mutating func drop(_ count: Int, from stream: WorkerStream, of id: DispatchID)
    throws(OutputStoreFailure)
  {
    dropped[stream.rawValue] = try Self.add(dropped[stream.rawValue] ?? 0, count, of: id)
  }

  static func add(_ left: Int, _ right: Int, of id: DispatchID) throws(OutputStoreFailure) -> Int {
    let (sum, overflow) = left.addingReportingOverflow(right)
    guard !overflow, left >= 0, right >= 0, sum <= maximumCount else {
      throw .unreadable(id, "output ledger byte count exceeds its bound")
    }
    return sum
  }
}
