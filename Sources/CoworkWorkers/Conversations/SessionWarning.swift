import CoworkFailures

/// Why a row's session would be refused, said before anybody dispatches: the
/// refusal's word, and the driver the row names beside it as a field of its
/// own, so nothing is read back out of joined text.
public struct SessionWarning: Codable, Equatable, Sendable {
  /// The word the refusal says at admission.
  public let word: FailureWord
  /// The driver the row's session names, or nil where it names none.
  public let driver: String?

  public init(
    word: FailureWord,
    driver: String?,
  ) {
    self.word = word
    self.driver = driver
  }
}
