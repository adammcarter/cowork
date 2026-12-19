import CoworkFiles
import Darwin

/// A status read that always fails with the error it was given, for code that
/// must name a failure it has no word of its own for.
public struct MockRefusingFileStatus: FileStatusReading {
  private let error: any Error & Sendable

  public init(throwing error: any Error & Sendable) {
    self.error = error
  }

  public func status(of _: Int32) throws -> stat {
    throw error
  }
}
