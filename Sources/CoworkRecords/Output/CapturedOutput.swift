import Foundation

/// One stream of one dispatch, as kept: the bytes still held, how many older
/// bytes gave way to a ceiling, and whether it is sealed.
public struct CapturedOutput: Equatable, Sendable {
  public let bytes: Data
  public let droppedBytes: Int
  public let sealed: Bool
  public let redactions: Int
  public let generation: String?
  public let flushed: Bool

  public init(
    bytes: Data,
    droppedBytes: Int,
    sealed: Bool,
    redactions: Int = 0,
    generation: String? = nil,
    flushed: Bool = false,
  ) {
    self.bytes = bytes
    self.droppedBytes = droppedBytes
    self.sealed = sealed
    self.redactions = redactions
    self.generation = generation
    self.flushed = flushed
  }

  public static let empty = CapturedOutput(bytes: Data(), droppedBytes: 0, sealed: false)
}
