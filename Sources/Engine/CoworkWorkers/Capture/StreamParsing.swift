import Foundation

/// Private protocol evidence is consumed before retention and never reconstructed from a tail.
protocol StreamParsing: Sendable {
  var boundaries: Int { get }
  var result: StreamResult? { get }
  var continuation: String? { get }
  var answer: String? { get }
  var diagnostics: [String] { get }
  mutating func consume(_ bytes: Data)
  mutating func finish()
}
