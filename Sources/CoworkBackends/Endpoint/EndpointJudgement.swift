import CoworkConfig
import Foundation

/// The acceptance order, which stops at the first thing that disqualifies a
/// response.
///
/// Written as an ORDER because "HTTP 200 decides nothing" is not a rule: left
/// as prose it leaves an implementation free to decode a valid-looking
/// completion out of an HTTP 500 body and call it success.
///
/// ```
///   1  transport fault    → failed. whatever DID arrive is retained, and
///                           "no response" is a claim of its own
///   2  a redirect         → failed, refused where it stands, never followed
///   3  status is not 200  → failed. NOT "outside 2xx": a completion-shaped
///                           202 means accepted for processing, and the body
///                           is NEVER decoded as a completion
///   4  not this dialect's one plain assistant message → failed
///   5  finish reason      → the dialect's stop word succeeded, anything else
///                           failed and quoted exactly
/// ```
enum EndpointJudgement {
  static func of(
    status: Int?,
    body: Data,
    fault: Int?,
    kind: ProviderKind,
    redaction: BackendRedaction,
  ) -> EndpointOutcome {
    let http = status.map { "endpoint.http=\($0)" }
    if let fault {
      // A fault does not establish that no response was observed. Cowork may
      // hold a status line and part of a body, and collapsing the two would
      // make the record say no response existed when it had read one.
      let arrived = http ?? (body.isEmpty ? "endpoint.no_response" : nil)
      let notes = ["endpoint.transport=\(fault)"] + [arrived].compactMap(\.self)
      return unjudged(body, notes, redaction: redaction)
    }
    guard let status else { return noResponse() }
    if (300 ... 399).contains(status) {
      return refused("endpoint.redirect=\(status)", body, leading: [], redaction: redaction)
    }
    guard status == 200 else {
      return refused("endpoint.http=\(status)", body, leading: [], redaction: redaction)
    }
    switch EndpointCompletion.validated(body, kind: kind) {
    case let .violation(word):
      let leading = [http].compactMap(\.self)
      return refused("endpoint.dialect=\(word)", body, leading: leading, redaction: redaction)
    case let .completion(completion):
      return judged(
        completion,
        kind: kind,
        leading: [http].compactMap(\.self),
        redaction: redaction,
      )
    }
  }

  /// Nothing answered and nothing said why.
  static func noResponse() -> EndpointOutcome {
    EndpointOutcome(
      succeeded: false,
      reason: "endpoint.no_response",
      notes: ["endpoint.no_response"] + EndpointUsage(source: .responseNotJudged).notes,
      usage: EndpointUsage(source: .responseNotJudged),
    )
  }

  /// Step 5, over a completion and nothing looser.
  ///
  /// The weakest honest rule there is, against the same kind of fact the CLI
  /// rule uses. The hedge lives in the evidence the ending carries rather than
  /// in the state, and the reason the provider emitted is quoted verbatim —
  /// `content_filter` means write a different prompt and `length` means ask
  /// for less, and a build that mapped both to one word would leave the two
  /// indistinguishable.
  private static func judged(
    _ completion: EndpointCompletion,
    kind: ProviderKind,
    leading: [String],
    redaction: BackendRedaction,
  ) -> EndpointOutcome {
    let finish = completion.finish.map { "endpoint.finish=\($0)" }
    let succeeded = completion.finish == nil || completion
      .finish == EndpointCompletion.stopWord(for: kind)
    // Failed or not, the words the provider actually said are kept: a
    // truncated generation still carries the half answer it produced.
    let message = redaction.text(completion.text)
    return EndpointOutcome(
      succeeded: succeeded,
      answer: Data(message.utf8),
      message: message.isEmpty ? nil : message,
      reason: succeeded ? nil : finish,
      notes: leading + [finish].compactMap(\.self) + completion.usage.notes,
      usage: completion.usage,
    )
  }

  /// A response cowork EXAMINED AND REFUSED.
  ///
  /// The note goes on the refusal channel and the bytes it is about beneath
  /// it: a body cowork refused is evidence about a failure rather than the
  /// answer this dispatch produced, so putting it on the answer channel would
  /// hand a caller a provider's error object as though the model had replied
  /// with it. Retained verbatim rather than summarised away — it is the only
  /// thing that tells an unloaded model from a bad request from a quota.
  private static func refused(
    _ diagnostic: String,
    _ body: Data,
    leading: [String],
    redaction: BackendRedaction,
  ) -> EndpointOutcome {
    var note = Data("cowork refused this response: \(diagnostic)\n".utf8)
    note.append(redaction.bytes(body))
    let usage = EndpointUsage(source: .responseNotJudged)
    return EndpointOutcome(
      succeeded: false,
      refusal: note,
      reason: diagnostic,
      notes: [diagnostic] + leading + usage.notes,
      usage: usage,
    )
  }

  /// A response cowork never got to judge — one cut short by a fault. What
  /// arrived is the transcript: cowork refused nothing here, it simply never
  /// saw the end. Usage is `response_not_judged`, so nothing is read as counts
  /// from a body nothing accepted.
  private static func unjudged(
    _ body: Data,
    _ notes: [String],
    redaction: BackendRedaction,
  ) -> EndpointOutcome {
    let usage = EndpointUsage(source: .responseNotJudged)
    return EndpointOutcome(
      succeeded: false,
      answer: redaction.bytes(body),
      reason: notes.first,
      notes: notes + usage.notes,
      usage: usage,
    )
  }
}
