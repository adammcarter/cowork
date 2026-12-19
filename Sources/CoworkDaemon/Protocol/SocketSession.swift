import CoworkContract
import CoworkFailures
import CoworkTransport

/// `SessionConnection` over one connection's wire.
///
/// Three things in order, exactly as the protocol says: the session states who
/// it is on the first line, the daemon says whether it is serving that session,
/// and then it is the session's own protocol until it hangs up. Nothing here
/// touches a descriptor — the channel does that — so every rule below is
/// provable by handing bytes to a fake.
public actor SocketSession: SessionConnection, FailureSaying {
  /// Lines refused, kept so that "refused BY NAME" has somewhere for the name
  /// to go. A count and the last one rather than all of them: a hostile
  /// connection must not be able to grow this without end.
  public private(set) var refusalCount = 0
  public private(set) var lastRefusal: FramingRefusal?

  private let clock: any Clock<Duration>
  private let writeDeadline: Duration
  private let helloDeadline: Duration
  private let frameLimit: Int
  private let watcher: (any CountWatching)?
  private var frameCapacity: CheckedContinuation<Void, Never>? {
    didSet {
      watcher?.counted(Self.pausedKey, is: frameCapacity == nil ? 0 : 1)
    }
  }

  public private(set) var peakPendingFrameCount = 0
  private var asksClaimed = false
  private var decoded: [(ask: SessionAsk, bytes: Int)] = []
  private var askConsumer: CheckedContinuation<SessionAsk?, Never>?
  private var asksEnded = false
  private var closed = false
  private var heldFrames = 0 {
    didSet {
      watcher?.counted(Self.heldKey, is: heldFrames)
    }
  }

  public var pendingFrameBytes: Int {
    decoded.reduce(0) { $0 + $1.bytes } + arrived.reduce(0) { bytes, frame in
      switch frame {
      case let .message(line): bytes + line.utf8.count
      case let .refused(refusal): bytes + refusal.description.utf8.count
      }
    }
  }

  var readerPausedForFrames: Bool {
    frameCapacity != nil
  }

  var pendingFrameCount: Int {
    heldFrames
  }

  /// Where a refused line is written: the daemon's stderr.
  let failures: any FailureReporting
  private let channel: any ByteChannel
  private let wire: ConnectionWire
  private let coder = WireCoder()
  /// What has been framed but not yet asked for, and whoever is asking.
  private var arrived: [Framed] = []
  private var asking: CheckedContinuation<Framed?, Never>?
  private var reading = false
  private var sending = 0
  private var hungUp = false
  private var closing: Task<Void, Never>?
  /// Callers waiting, right now, for the channel's one release to finish.
  private var releasing = 0 {
    didSet {
      watcher?.counted(Self.releasingKey, is: releasing)
    }
  }

  /// How long one write may stay blocked before the session is let go.
  public static let defaultWriteDeadline: Duration = .seconds(10)
  /// How long a connection has to say who it is.
  public static let defaultHelloDeadline: Duration = .seconds(30)
  /// How many framed asks may wait to be consumed before reading pauses.
  public static let defaultFrameLimit = 64
  /// How many bytes may wait to be written before the session is let go.
  public static let defaultOutboundBudget = 4 * 1024 * 1024

  public init(
    over channel: any ByteChannel,
    through writes: any Serialising = WriteTurns(),
    clock: any Clock<Duration>,
    writeDeadline: Duration = SocketSession.defaultWriteDeadline,
    helloDeadline: Duration = SocketSession.defaultHelloDeadline,
    frameLimit: Int = SocketSession.defaultFrameLimit,
    outboundBudget: Int = SocketSession.defaultOutboundBudget,
    failures: any FailureReporting = StandardErrorFailures(),
  ) {
    self.init(
      over: channel,
      through: writes,
      clock: clock,
      writeDeadline: writeDeadline,
      helloDeadline: helloDeadline,
      frameLimit: frameLimit,
      outboundBudget: outboundBudget,
      watcher: nil,
      failures: failures,
    )
  }

  private init(
    over channel: any ByteChannel,
    through writes: any Serialising,
    clock: any Clock<Duration>,
    writeDeadline: Duration,
    helloDeadline: Duration,
    frameLimit: Int,
    outboundBudget: Int,
    watcher: (any CountWatching)?,
    failures: any FailureReporting,
  ) {
    self.watcher = watcher
    self.failures = failures
    self.frameLimit = max(1, frameLimit)
    self.channel = channel
    self.clock = clock
    self.writeDeadline = writeDeadline
    self.helloDeadline = helloDeadline
    wire = ConnectionWire(over: channel, through: writes, outboundBudget: outboundBudget)
  }

  /// The first line, and nothing derived from THIS process: its pid, working
  /// directory and environment are the daemon's, and a record stamped from
  /// them would say every dispatch on the machine came from one place.
  public func hello() async throws(AttachRefusal) -> SessionHello {
    let clock = clock
    let deadline = expire(after: helloDeadline, on: clock)
    defer { deadline.cancel() }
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
    guard !hungUp else {
      await releaseChannel()
      return
    }
    if case .serving = greeting {
      await channel.admissionComplete()
    }
    startReading()
    let clock = clock
    let deadline = expire(after: writeDeadline, on: clock)
    defer { deadline.cancel() }
    sending += 1
    defer { sending -= 1 }
    let coder = coder
    /// Nothing is done about a greeting that will not go out: the only thing
    /// it could have said is that this connection is over, and it is.
    try? await wire.send { try? coder.encode(greeting) }
  }

  public func reply(_ answer: SessionAnswer) async throws(WireFault) {
    guard !hungUp else { throw .theWireHasBeenLetGo }
    startReading()
    let deadline = expire(after: writeDeadline, on: clock)
    defer { deadline.cancel() }
    sending += 1
    defer { sending -= 1 }
    let coder = coder
    try await wire.send { try? coder.encode(answer) }
  }

  public func asks() async -> AsyncStream<SessionAsk> {
    guard !asksClaimed else { return AsyncStream { $0.finish() } }
    asksClaimed = true
    startReading()
    Task { await decodeAsks() }
    return AsyncStream(unfolding: { await self.nextAsk() }, onCancel: {
      Task { await self.close() }
    })
  }

  private func nextAsk() async -> SessionAsk? {
    if !decoded.isEmpty {
      let value = decoded.removeFirst()
      consumedFrame()
      return value.ask
    }
    guard !asksEnded else { return nil }
    return await withCheckedContinuation { askConsumer = $0 }
  }

  /// Frame credits transfer to decoded asks, and return only at consumption.
  /// Malformed input is still refused eagerly, even before the first next().
  private func decodeAsks() async {
    while let framed = await next(consuming: false) {
      guard !closed else { break }
      switch framed {
      case let .message(line):
        if let ask = try? coder.decode(SessionAsk.self, from: line) {
          if let consumer = askConsumer {
            askConsumer = nil
            consumedFrame()
            consumer.resume(returning: ask)
          } else {
            decoded.append((ask, line.utf8.count))
          }
        } else {
          consumedFrame()
          await refuse(.notSomethingCoworkSays(line), request: RegistryShape.request(in: line))
        }
      case let .refused(refusal):
        consumedFrame()
        await refuse(refusal)
      }
    }
    asksEnded = true
    askConsumer?.resume(returning: nil)
    askConsumer = nil
  }

  public func close() async {
    closed = true
    hangUp()
    arrived.removeAll(keepingCapacity: false)
    decoded.removeAll(keepingCapacity: false)
    heldFrames = 0
    asksEnded = true
    askConsumer?.resume(returning: nil)
    askConsumer = nil
    await releaseChannel()
  }

  /// Releasing the descriptor need not discard complete input. EOF releases
  /// blocked writes while the asks consumer still owns the queued frames.
  private func releaseChannel() async {
    releasing += 1
    defer { releasing -= 1 }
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
  private func next(consuming: Bool = true) async -> Framed? {
    startReading()
    let framed: Framed?
    if !arrived.isEmpty {
      framed = arrived.removeFirst()
    } else if hungUp {
      return nil
    } else {
      framed = await withCheckedContinuation { asking = $0 }
    }
    if consuming, framed != nil {
      consumedFrame()
    }
    return framed
  }

  private func consumedFrame() {
    heldFrames = max(0, heldFrames - 1)
    if heldFrames <= frameLimit / 2 {
      frameCapacity?.resume()
      frameCapacity = nil
    }
  }

  private func startReading() {
    guard !reading, !hungUp else { return }
    reading = true
    Task {
      var frames = LineFrames()
      for await chunk in await channel.bytes() {
        guard !hungUp else { break }
        var start = chunk.startIndex
        while start < chunk.endIndex, !hungUp {
          while heldFrames >= frameLimit, !hungUp {
            await withCheckedContinuation { frameCapacity = $0 }
          }
          guard !hungUp else { break }
          let end = chunk[start...].firstIndex(of: 10).map { $0 + 1 } ?? chunk.endIndex
          for said in frames.take(chunk[start ..< end]) {
            deliver(said)
          }
          start = end
        }
      }
      /// A partial message left unfinished at the hang-up is never delivered.
      hangUp()
      // A read half-close may leave the peer's unread receive buffer full.
      // Closing the channel wakes that write's readiness wait immediately.
      if sending > 0 {
        await releaseChannel()
      }
    }
  }

  private func expire<C: Clock>(after bound: Duration, on clock: C) -> Task<Void, Never>
    where C.Duration == Duration
  {
    let deadline = clock.now.advanced(by: bound)
    return Task {
      do { try await clock.sleep(until: deadline, tolerance: nil) } catch { return }
      guard !Task.isCancelled else { return }
      await close()
    }
  }

  private func deliver(_ said: Framed) {
    heldFrames += 1
    peakPendingFrameCount = max(peakPendingFrameCount, heldFrames)
    guard let asking else {
      arrived.append(said)
      return
    }
    self.asking = nil
    asking.resume(returning: said)
  }

  private func hangUp() {
    hungUp = true
    frameCapacity?.resume()
    frameCapacity = nil
    guard let asking else { return }
    self.asking = nil
    asking.resume(returning: nil)
  }

  private func refuse(_ refusal: FramingRefusal, request: String = "") async {
    let bounded = refusal.bounded
    note(bounded)
    let said = await say(bounded)
    try? await reply(SessionAnswer(request: ClientExcerpt.of(request), result: said))
  }

  private func note(_ refusal: FramingRefusal) {
    refusalCount += 1
    lastRefusal = refusal
  }
}

/// What a test watches a session by. Nothing in a running daemon watches.
package extension SocketSession {
  /// What `pendingFrameCount` is told to as it moves.
  static let heldKey = "session.heldFrames"
  /// One while the reader is parked for frame credits, zero otherwise.
  static let pausedKey = "session.pausedForFrames"
  /// How many callers are waiting on the channel's one release.
  static let releasingKey = "session.releasing"

  /// A session whose held frames, frame pause and waits on its release are
  /// told to `watcher` as they move.
  init(
    over channel: any ByteChannel,
    clock: any Clock<Duration>,
    frameLimit: Int = SocketSession.defaultFrameLimit,
    watching watcher: any CountWatching,
    failures: any FailureReporting = StandardErrorFailures(),
  ) {
    self.init(
      over: channel,
      through: WriteTurns(),
      clock: clock,
      writeDeadline: Self.defaultWriteDeadline,
      helloDeadline: Self.defaultHelloDeadline,
      frameLimit: frameLimit,
      outboundBudget: Self.defaultOutboundBudget,
      watcher: watcher,
      failures: failures,
    )
  }
}
