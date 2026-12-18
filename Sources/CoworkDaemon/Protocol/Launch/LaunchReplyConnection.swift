import CoworkTransport

/// Collects legacy launch refusals without putting a Greeting into an answer stream.
actor LaunchReplyConnection: SessionConnection {
  private(set) var refusal: String?
  func hello() throws(AttachRefusal) -> SessionHello {
    throw .hungUpBeforeSayingWhoItWas
  }

  func say(_ greeting: Greeting) {
    refusal = greeting.plainWords
  }

  func asks() -> AsyncStream<SessionAsk> {
    AsyncStream { $0.finish() }
  }

  func reply(_: SessionAnswer) {}
  func leaving(_: LeavingNotice) {}
  func close() {}
}
