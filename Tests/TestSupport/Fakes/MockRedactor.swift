import CoworkWorkers
import Foundation

/// A visible replacement at the redaction seam, independent of credential matching.
public struct MockRedactor: Redacting {
  public init() {}
  public mutating func consume(_ bytes: Data) -> Data {
    Data("safe".utf8)
  }

  public mutating func finish() -> Data {
    Data("end".utf8)
  }
}
