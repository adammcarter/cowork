/// `SessionConnection` over one connection's wire.
///
/// Three things in order, exactly as the protocol says: the session states who
/// it is on the first line, the daemon says whether it is serving that session,
/// and then it is the session's own protocol until it hangs up. Nothing here
/// touches a descriptor — the channel does that — so every rule below is
/// provable by handing bytes to a fake.
public actor SocketSession: SessionConnection {
  /// Lines refused, kept so that "refused BY NAME" has somewhere for the name
  /// to go. A count and the last one rather than all of them: a hostile
  /// connection must not be able to grow this without end.
  public private(set) var refusalCount = 0
  public private(set) var lastRefusal: FramingRefusal?

  private let channel: any ByteChannel
  private let wire: ConnectionWire
  private let coder = WireCoder()
  /// What has been framed but not yet asked for, and whoever is asking.
  private var arrived: [Framed] = []
  private var asking: CheckedContinuation<Framed?, Never>?
  private var reading = false
  private var hungUp = false
  private var closing: Task<Void, Never>?

  public init(over channel: any ByteChannel, through writes: any Serialising = WriteTurns()) {
    self.channel = channel
    wire = ConnectionWire(over: channel, through: writes)
  }

  /// The first line, and nothing derived from THIS process: its pid, working
  /// directory and environment are the daemon's, and a record stamped from
  /// them would say every dispatch on the machine came from one place.
  public func hello() async throws(AttachRefusal) -> SessionHello {
    guard let first = await next() else { throw .hungUpBeforeSayingWhoItWas }
    switch first {
    case let .message(line):
      guard let said = try? coder.decode(SessionHello.self, from: line) else {
        throw .saidSomethingThatIsNotAHello
      }
      return said
    case .refused(.aLineTooLongToBeAMessage):
      throw .saidTooMuchBeforeItsFirstNewline
    case .refused:
      throw .saidSomethingThatIsNotAHello
    }
  }

  public func say(_ greeting: Greeting) async {
    guard let said = try? coder.encode(greeting) else { return }
    /// Nothing is done about a greeting that will not go out: the only thing
    /// it could have said is that this connection is over, and it is.
    try? await wire.send(said)
  }

  public func asks() async -> AsyncStream<SessionAsk> {
    let (stream, continuation) = AsyncStream<SessionAsk>.makeStream()
    Task {
      while let framed = await next() {
        switch framed {
        case let .message(line):
          guard let ask = try? coder.decode(SessionAsk.self, from: line) else {
            /// REFUSING A LINE IS NEVER REFUSING THE CONNECTION. A session that
            /// sends one bad message still has an hour-long worker running.
            note(.notSomethingCoworkSays(line))
            continue
          }
          continuation.yield(ask)
        case let .refused(refusal):
          note(refusal)
        }
      }
      continuation.finish()
    }
    return stream
  }

  public func close() async {
    if let closing {
      await closing.value
      return
    }
    let close = Task { await channel.letGo() }
    closing = close
    await close.value
  }

  /// The next thing this connection said, whole — from ONE reader, so the
  /// hello and the asks that follow it read the same stream in order.
  private func next() async -> Framed? {
    if !reading {
      reading = true
      read()
    }
    if !arrived.isEmpty {
      return arrived.removeFirst()
    }
    if hungUp {
      return nil
    }
    return await withCheckedContinuation { asking = $0 }
  }

  private func read() {
    Task {
      var frames = LineFrames()
      for await chunk in await channel.bytes() {
        for said in frames.take(chunk) {
          deliver(said)
        }
      }
      /// A partial message left unfinished at the hang-up is never delivered.
      hangUp()
    }
  }

  private func deliver(_ said: Framed) {
    guard let asking else {
      arrived.append(said)
      return
    }
    self.asking = nil
    asking.resume(returning: said)
  }

  private func hangUp() {
    hungUp = true
    guard let asking else { return }
    self.asking = nil
    asking.resume(returning: nil)
  }

  private func note(_ refusal: FramingRefusal) {
    refusalCount += 1
    lastRefusal = refusal
  }
}
