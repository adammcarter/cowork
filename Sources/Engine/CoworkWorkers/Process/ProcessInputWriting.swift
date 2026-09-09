import Foundation

/// A live process input accepting protocol bytes without conversation framing.
public protocol ProcessInputWriting: Sendable {
  func writeInput(_ bytes: Data) async throws(InputFailure)
  func closeInput() async
}
