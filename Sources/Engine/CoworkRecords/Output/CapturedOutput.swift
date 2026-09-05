import Foundation

/// One stream of one dispatch, as kept: the bytes still held, how many older
/// bytes gave way to a ceiling, and whether it is sealed.
public struct CapturedOutput: Equatable, Sendable {
  public let bytes: Data
  public let droppedBytes: Int
  public let sealed: Bool

  public init(bytes: Data, droppedBytes: Int, sealed: Bool) {
    self.bytes = bytes
    self.droppedBytes = droppedBytes
    self.sealed = sealed
  }

  public static let empty = CapturedOutput(bytes: Data(), droppedBytes: 0, sealed: false)
}
