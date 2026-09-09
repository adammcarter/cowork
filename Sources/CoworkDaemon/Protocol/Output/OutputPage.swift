import CoworkTransport
import Foundation

/// Exact retained output, paged at an absolute stream byte offset.
public struct OutputPage: Codable, Sendable {
  public let bytes: Data
  public let offset: Int
  public let nextOffset: Int?
  public let droppedBytes: Int
  public let sealed: Bool
  public init(bytes: Data, offset: Int, nextOffset: Int?, droppedBytes: Int, sealed: Bool) {
    self.bytes = bytes
    self.offset = offset
    self.nextOffset = nextOffset
    self.droppedBytes = droppedBytes
    self.sealed = sealed
  }
}
