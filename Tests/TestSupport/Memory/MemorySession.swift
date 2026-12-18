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
  /// What the daemon has said and done to this connection, counted where a
  /// test can wait on it: "greetings", "closes" and "answers".
  private let counts = Tally()

  /// The answer to `request`, once the daemon has given it, or nil if this
  /// task is cancelled first.
  public func answer(for request: String) async -> SessionAnswer? {
    while !Task.isCancelled {
      if let found = answers.first(where: { $0.request == request }) {
        return found
      }
      await counts.reach("answers", answers.count + 1)
    }
    return answers.first { $0.request == request }
  }

  public func reply(_ answer: SessionAnswer) {
    answers.append(answer)
    counts.add("answers")
  }

  /// Returns once the daemon has greeted this connection `count` times.
  public func greeted(_ count: Int = 1) async {
    await counts.reach("greetings", count)
  }

  /// Returns once the daemon has closed this connection `count` times.
  public func closed(_ count: Int = 1) async {
    await counts.reach("closes", count)
  }

  /// Returns once the daemon has answered `count` asks on this connection.
  public func answered(_ count: Int) async {
    await counts.reach("answers", count)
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
      // Never arrives on its own, and ends when cancelled, so the daemon's
      // serving task ends cleanly when the test is over.
      await Tally.untilCancelled()
      throw .hungUpBeforeSayingWhoItWas
    }
  }

  public func say(_ greeting: Greeting) {
    greetings.append(greeting)
    counts.add("greetings")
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
    counts.add("closes")
  }

  /// The last thing the daemon said, which is the answer to whether it is
  /// serving this session.
  public var greeting: Greeting? {
    greetings.last
  }
}
