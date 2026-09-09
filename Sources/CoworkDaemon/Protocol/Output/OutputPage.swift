import CoworkRecords
import CoworkTransport
import Foundation

/// Exact retained output, paged at an absolute stream byte offset.
public struct OutputPage: Codable, Sendable {
  public let bytes: Data
  public let offset: Int
  public let nextOffset: Int?
  public let droppedBytes: Int
  public let sealed: Bool
  public let redactions: Int
  public let generation: String?
  public let flushed: Bool
  public let endCause: String?
  /// Which answer this page is: available, truncated, empty, purged,
  /// never_captured or lost_to_crash.
  public let availability: String
  /// How this channel stopped, in its own words.
  public let channelEnding: String?
  /// Present exactly when the answer is purged.
  public let purgeReason: String?
  /// Whether the retained bytes are provably the end of what the worker said.
  public let completeSuffix: Bool
  public init(
    bytes: Data,
    offset: Int,
    nextOffset: Int?,
    droppedBytes: Int,
    sealed: Bool,
    redactions: Int = 0,
    generation: String? = nil,
    flushed: Bool = false,
    endCause: String? = nil,
    availability: String = OutputAvailability.available.rawValue,
    channelEnding: String? = nil,
    purgeReason: String? = nil,
    completeSuffix: Bool = false,
  ) {
    self.bytes = bytes
    self.offset = offset
    self.nextOffset = nextOffset
    self.droppedBytes = droppedBytes
    self.sealed = sealed
    self.redactions = redactions
    self.generation = generation
    self.flushed = flushed
    self.endCause = endCause
    self.availability = availability
    self.channelEnding = channelEnding
    self.purgeReason = purgeReason
    self.completeSuffix = completeSuffix
  }
}
