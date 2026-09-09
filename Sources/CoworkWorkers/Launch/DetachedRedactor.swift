import CoworkRecords
import Foundation

/// Detached finalization uses the same byte matcher as pipe capture.
struct DetachedRedactor: OutputTransforming {
  private var redactor: any Redacting

  init(secrets: Set<String> = []) {
    redactor = credentialRedactor(secrets: secrets)
  }

  mutating func consume(_ bytes: Data) -> Data {
    redactor.consume(bytes)
  }

  mutating func finish() -> Data {
    redactor.finish()
  }
}
