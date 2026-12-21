import CoworkToolKit

// @use-case:tools.sdk-session.a-transcript-address-offers-completions#protocol
/// The completions a session offers for one argument of a resource template:
/// what is suggested, never how the answer is carried.
package protocol CompletionServing: Sendable {
  /// The suggestions for `argument` of the template `template`, given the
  /// text the client has typed so far: the answer's `completion` member, its
  /// `values` with `total` and `hasMore` where they are known. Completions
  /// are a convenience, so nothing here is refused: a template, an argument
  /// or a daemon with nothing to offer answers an empty list.
  func complete(template: String, argument: String, typed: String) async -> JSON
}

// @use-case:end tools.sdk-session.a-transcript-address-offers-completions#protocol
