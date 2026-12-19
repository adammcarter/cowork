import CoworkContract
import Foundation

/// Immutable traversal position. Unknown ordering metadata sorts before dated records.
public struct RecordKey: Codable, Sendable, Comparable {
  public let startedAt: Date
  public let id: DispatchID
  public init(startedAt: Date, id: DispatchID) {
    self.startedAt = startedAt
    self.id = id
  }

  public static func < (lhs: Self, rhs: Self) -> Bool {
    (lhs.startedAt, lhs.id.value) < (rhs.startedAt, rhs.id.value)
  }
}
