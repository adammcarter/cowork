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
  /// How the channel stopped, when cowork observed it.
  public let ending: StreamEnding?
  /// This generation was removed by a sweep; the record outlived its bytes.
  public let purged: Bool
  /// Capture evidence exists at all. False on a record whose build kept none.
  public let captured: Bool

  public init(
    bytes: Data,
    droppedBytes: Int,
    sealed: Bool,
    redactions: Int = 0,
    generation: String? = nil,
    flushed: Bool = false,
    ending: StreamEnding? = nil,
    purged: Bool = false,
    captured: Bool = true,
  ) {
    self.bytes = bytes
    self.droppedBytes = droppedBytes
    self.sealed = sealed
    self.redactions = redactions
    self.generation = generation
    self.flushed = flushed
    self.ending = ending
    self.purged = purged
    self.captured = captured
  }

  /// Nothing kept and no evidence anything ever was — a stream never written,
  /// or a dispatch whose build captured nothing.
  public static let empty = CapturedOutput(
    bytes: Data(),
    droppedBytes: 0,
    sealed: false,
    captured: false,
  )
}
