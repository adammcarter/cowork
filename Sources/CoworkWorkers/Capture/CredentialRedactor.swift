import Foundation

/// Retains at most longest-pattern minus one undecidable bytes between reads.
struct CredentialRedactor: Redacting {
  private let patterns: [[UInt8]]
  private let starts: Set<UInt8>
  private var carry: [UInt8] = []
  private static let marker = Array("[cowork-redacted-credential]".utf8)

  init(secrets: Set<String>) {
    patterns = secrets.map { Array($0.utf8) }.filter { $0.count >= 12 }
      .sorted { $0.count > $1.count }
    starts = Set(patterns.compactMap(\.first))
  }

  mutating func consume(_ bytes: Data) -> Data {
    guard let longest = patterns.first?.count else { return bytes }
    carry.append(contentsOf: bytes)
    return publish(holding: longest - 1)
  }

  mutating func finish() -> Data {
    publish(holding: 0)
  }

  private mutating func publish(holding count: Int) -> Data {
    let end = max(0, carry.count - count)
    var result = Data()
    var index = 0
    var literal = 0
    while index < end {
      if starts.contains(carry[index]), let match = patterns.first(where: {
        carry[index...].starts(with: $0)
      }) {
        result.append(contentsOf: carry[literal ..< index])
        result.append(contentsOf: Self.marker)
        index += match.count
        literal = index
      } else {
        index += 1
      }
    }
    result.append(contentsOf: carry[literal ..< index])
    carry.removeFirst(index)
    return result
  }
}
