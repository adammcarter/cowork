import CoworkTransport

/// Closing an admitted connection is joined, whether requested by its session
/// task or by daemon shutdown. Closing also releases a suspended hello reader.
actor ManagedConnection: SessionConnection {
  private let connection: any SessionConnection
  private var closing: Task<Void, Never>?

  init(_ connection: any SessionConnection) {
    self.connection = connection
  }

  func hello() async throws(AttachRefusal) -> SessionHello {
    try await connection.hello()
  }

  func say(_ greeting: Greeting) async {
    await connection.say(greeting)
  }

  func asks() async -> AsyncStream<SessionAsk> {
    await connection.asks()
  }

  func reply(_ answer: SessionAnswer) async throws(WireFault) {
    try await connection.reply(answer)
  }

  func close() async {
    if let closing {
      await closing.value
      return
    }
    let task = Task { await connection.close() }
    closing = task
    await task.value
  }
}
