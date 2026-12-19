import Foundation

/// What one endpoint response came to: what cowork kept, the one line the
/// ending carries, and every measurement observed on the way.
///
/// It decides nothing about the DISPATCH. Whether this becomes the ending is
/// the launcher's to arbitrate, and a response landing after a cancellation is
/// retained beneath the ending that stood rather than promoted over it.
public struct EndpointOutcome: Sendable, Equatable {
  /// Whether the response was accepted as this dialect's completed answer.
  public let succeeded: Bool
  /// The model's own words, or — for a response cowork never got to judge —
  /// the bytes that did arrive. Empty for a response cowork examined and
  /// refused: a refused body is evidence about a failure rather than the
  /// answer this dispatch produced.
  public let answer: Data
  /// The assistant message cowork judged, redacted, which the ending keeps as
  /// its answer. Nil for a response cowork refused or never got to judge: the
  /// bytes of a cut transfer are the transcript, never the model's answer.
  public let message: String?
  /// Cowork's own note, and beneath it the bytes the note is about.
  public let refusal: Data
  /// The one line the ending carries; nil where nothing disqualified the
  /// response.
  public let reason: String?
  /// Everything observed, in reading order. The first is the disqualifier.
  public let notes: [String]
  /// The counts this response reported, or the reason none were read.
  public let usage: EndpointUsage

  public init(
    succeeded: Bool,
    answer: Data = Data(),
    message: String? = nil,
    refusal: Data = Data(),
    reason: String? = nil,
    notes: [String] = [],
    usage: EndpointUsage,
  ) {
    self.succeeded = succeeded
    self.answer = answer
    self.message = message
    self.refusal = refusal
    self.reason = reason
    self.notes = notes
    self.usage = usage
  }
}
