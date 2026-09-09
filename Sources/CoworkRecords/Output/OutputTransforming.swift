import Foundation

/// Bounded incremental transformation of a completed kernel stream.
public protocol OutputTransforming: Sendable {
  mutating func consume(_ bytes: Data) -> Data
  mutating func finish() -> Data
}
