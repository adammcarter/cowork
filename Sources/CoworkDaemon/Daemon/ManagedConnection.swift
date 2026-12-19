import CoworkContract
import CoworkTransport

/// Closing an admitted connection is joined, whether requested by its session
/// task or by daemon shutdown. Closing also releases a suspended hello reader.
actor ManagedConnection: SessionConnection {
  private let connection: any SessionConnection
  private var closing: Task<Void, Never>?
  private var served = false
  private var leavingReason: String?
  private var told = false

  init(_ connection: any SessionConnection) {
    self.connection = connection
  }

  func hello() async throws(AttachRefusal) -> SessionHello {
    try await connection.hello()
  }

  func say(_ greeting: Greeting) async {
    await connection.say(greeting)
    guard case .serving = greeting else { return }
    served = true
    await tell()
  }

  func asks() async -> AsyncStream<SessionAsk> {
    await connection.asks()
  }

  func reply(_ answer: SessionAnswer) async throws(WireFault) {
    try await connection.reply(answer)
  }

  // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#after-the-greeting
  /// Said once, as this wire's own `leaving` greeting, and only to a session
  /// that was served: one not yet greeted hears it right after its greeting,
  /// never in its place.
  func leaving(because reason: String) async {
    leavingReason = reason
    await tell()
  }

  private func tell() async {
    guard served, !told, let leavingReason else { return }
    told = true
    await connection.say(.leaving(reason: leavingReason))
  }

  // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#after-the-greeting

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
