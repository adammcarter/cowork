import CoworkDaemon
import CoworkTransport
import Foundation

/// One session's connection, scripted: what it says it is, what it asks for,
/// and when it hangs up. Everything the daemon says back is kept, because the
/// greeting IS the daemon's answer and there is nothing else to read.
public actor MemorySession: SessionConnection {
  /// How the connection opens.
  public enum Opening: Sendable {
    /// Says who it is, at once.
    case says(SessionHello)
    /// Hangs up before saying who it is.
    case hangsUp
    /// Never finishes saying. The connection that stalls part-way through, and
    /// must hold up nobody else.
    case stalls
  }

  public private(set) var greetings: [Greeting] = []
  public private(set) var closes = 0
  public private(set) var answers: [SessionAnswer] = []

  public func answer(for request: String) async -> SessionAnswer? {
    _ = await eventually { await self.answers.contains { $0.request == request } }
    return answers.first { $0.request == request }
  }

  public func reply(_ answer: SessionAnswer) {
    answers.append(answer)
  }

  private let opening: Opening
  private var pending: [SessionAsk] = []
  private var asking: AsyncStream<SessionAsk>.Continuation?
  private var hungUp = false

  public init(_ opening: Opening) {
    self.opening = opening
  }

  public init(saying hello: SessionHello) {
    opening = .says(hello)
  }

  public func hello() async throws(AttachRefusal) -> SessionHello {
    switch opening {
    case let .says(hello):
      return hello
    case .hangsUp:
      throw .hungUpBeforeSayingWhoItWas
    case .stalls:
      // Long enough never to arrive inside a test, and cancellable, so the
      // daemon's serving task ends cleanly when the test is over.
      try? await Task.sleep(for: .seconds(600))
      throw .hungUpBeforeSayingWhoItWas
    }
  }

  public func say(_ greeting: Greeting) {
    greetings.append(greeting)
  }

  public func asks() -> AsyncStream<SessionAsk> {
    let (stream, continuation) = AsyncStream<SessionAsk>.makeStream()
    for ask in pending {
      continuation.yield(ask)
    }
    pending = []
    asking = continuation
    if hungUp {
      continuation.finish()
    }
    return stream
  }

  /// The session asks for something. Asked before the daemon is listening, it
  /// is held rather than lost.
  public func ask(_ ask: SessionAsk) {
    if let asking {
      asking.yield(ask)
    } else {
      pending.append(ask)
    }
  }

  /// The session hangs up. Its work stays with the daemon; that is the point.
  public func hangUp() {
    hungUp = true
    asking?.finish()
  }

  public func close() {
    closes += 1
  }

  /// The last thing the daemon said, which is the answer to whether it is
  /// serving this session.
  public var greeting: Greeting? {
    greetings.last
  }
}
