import CoworkWire
import Foundation

/// `ByteChannel` with no socket: the test decides what arrives, how much of a
/// write is taken, and when the far end goes.
///
/// A LOCK rather than an actor, because the two calls that matter are the ones
/// the real channel makes BLOCKING on purpose — `push` and `waitForRoom` — and
/// a fake that made them async would prove nothing about the type whose whole
/// job is to keep those two off the cooperative pool.
public final class MemoryChannel: ByteChannel, @unchecked Sendable {
  /// How much of each push the far end will take. `nil` means all of it.
  public enum Room: Sendable {
    /// Takes everything, every time.
    case unlimited
    /// Takes at most this many bytes per push.
    case atMost(Int)
    /// Takes nothing, ever: the far end is not reading.
    case none
  }

  private let guarded = NSLock()
  private var written: [UInt8] = []
  private var faults: [WireFault] = []
  private var room: Room
  private var held: Int?
  private var lets = 0
  private var waits = 0
  private var attempts = 0
  private var arriving: AsyncStream<[UInt8]>.Continuation?
  private var waiting: [[UInt8]] = []
  private var closed = false
  private let journal: WireJournal?
  private let named: String

  public init(room: Room = .unlimited, journal: WireJournal? = nil, named: String = "channel") {
    self.room = room
    self.journal = journal
    self.named = named
  }

  // MARK: - What the wire sees

  public func bytes() async -> AsyncStream<[UInt8]> {
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream()
    let held = guarded.withLock {
      let held = waiting
      waiting = []
      arriving = continuation
      return held
    }
    for chunk in held {
      continuation.yield(chunk)
    }
    if guarded.withLock({ closed }) {
      continuation.finish()
    }
    return stream
  }

  public func push(_ bytes: ArraySlice<UInt8>) throws(WireFault) -> Int {
    note("push")
    // The fault is answered rather than thrown from inside the lock: a typed
    // throw does not travel out through `withLock`.
    let (taken, fault): (Int, WireFault?) = guarded.withLock {
      attempts += 1
      if lets > 0 {
        return (0, .theWireHasBeenLetGo)
      }
      if !faults.isEmpty {
        return (0, faults.removeFirst())
      }
      if let held, written.count >= held {
        return (0, nil)
      }
      switch room {
      case .unlimited:
        written.append(contentsOf: bytes)
        return (bytes.count, nil)
      case let .atMost(most):
        let taking = Swift.min(most, bytes.count)
        written.append(contentsOf: bytes.prefix(taking))
        return (taking, nil)
      case .none:
        return (0, nil)
      }
    }
    if let fault {
      throw fault
    }
    return taken
  }

  /// Blocks, briefly, exactly as the real one does. A fake that returned at
  /// once would let a write with no room spin a thread flat out, and would
  /// prove nothing about the type whose job is to keep that wait off the
  /// threads every session's work shares.
  public func waitForRoom() {
    note("wait")
    guarded.withLock { waits += 1 }
    Thread.sleep(forTimeInterval: 0.005)
  }

  public func letGo() async {
    note("letGo")
    let continuation = guarded.withLock { () -> AsyncStream<[UInt8]>.Continuation? in
      lets += 1
      closed = true
      return arriving
    }
    continuation?.finish()
  }

  // MARK: - What the test does

  /// Bytes arrive from the far end. Handed before anybody is reading, they are
  /// held rather than lost.
  public func arrive(_ chunk: [UInt8]) {
    let continuation = guarded.withLock { () -> AsyncStream<[UInt8]>.Continuation? in
      guard let arriving else {
        waiting.append(chunk)
        return nil
      }
      return arriving
    }
    continuation?.yield(chunk)
  }

  /// The far end hangs up.
  public func hangUp() {
    let continuation = guarded.withLock { () -> AsyncStream<[UInt8]>.Continuation? in
      closed = true
      return arriving
    }
    continuation?.finish()
  }

  /// The far end starts taking bytes again.
  public func makeRoom(_ room: Room = .unlimited) {
    guarded.withLock { self.room = room }
  }

  /// Take nothing more once this many bytes are in, until let through.
  ///
  /// This is what holds a large write mid-message for as long as a test needs
  /// it there. Without it the write simply finishes first, and a test meaning
  /// to prove "nothing splices into a reply in flight" proves nothing at all,
  /// because no reply was ever in flight.
  public func hold(after bytes: Int) {
    guarded.withLock { held = bytes }
  }

  /// The far end starts reading again.
  public func letThrough() {
    guarded.withLock { held = nil }
  }

  /// The next push fails with this, once.
  public func fail(with fault: WireFault) {
    guarded.withLock { faults.append(fault) }
  }

  /// How many times anything has tried to push, taken or not.
  public var pushAttempts: Int {
    guarded.withLock { attempts }
  }

  /// Every byte the wire has pushed, in the order it pushed them.
  public var pushed: [UInt8] {
    guarded.withLock { written }
  }

  /// What was pushed, as the whole lines it framed up into.
  public var lines: [String] {
    var frames = LineFrames()
    return frames.take(pushed).compactMap {
      guard case let .message(said) = $0 else { return nil }
      return said
    }
  }

  /// How many times the wire waited for room.
  public var waitedForRoom: Int {
    guarded.withLock { waits }
  }

  /// How many times this end was let go.
  public var releases: Int {
    guarded.withLock { lets }
  }

  private func note(_ what: String) {
    journal?.note("\(named).\(what)")
  }
}
