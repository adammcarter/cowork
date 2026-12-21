// @use-case:tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#ended-transcripts
/// The transcripts of a dispatch whose watch ended because the dispatch did:
/// each address now names a transcript that will not grow, so a client
/// listening for it is told it changed.
package struct EndedTranscripts: Sendable, Equatable {
  /// The addresses of the dispatch's transcripts, one per stream.
  package let addresses: [String]

  package init(addresses: [String]) {
    self.addresses = addresses
  }
}

// @use-case:end tools.sdk-session.a-transcript-is-announced-when-its-dispatch-ends#ended-transcripts
