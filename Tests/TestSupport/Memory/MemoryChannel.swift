import CoworkDaemon
import CoworkTransport
import Synchronization

/// `ByteChannel` with no socket: the test decides what arrives, how much of a
/// write is taken, and when the far end goes.
///
/// A `Mutex` rather than an actor so a test can read what happened without a
/// suspension of its own — the rules under test are rules about ordering, and
/// an observer that suspends changes what it observes.
public final class MemoryChannel: ByteChannel, Sendable {
  /// How much of each push the far end will take. `nil` means all of it.
  public enum Room: Sendable {
    /// Takes everything, every time.
    case unlimited
    /// Takes at most this many bytes per push.
    case atMost(Int)
    /// Takes nothing, ever: the far end is not reading.
    case none
  }

  private struct State {
    var written: [UInt8] = []
    var faults: [WireFault] = []
    var room: Room
    var held: Int?
    var lets = 0
    var waits = 0
    var attempts = 0
    var arriving: AsyncStream<[UInt8]>.Continuation?
    var waiting: [[UInt8]] = []
    var closed = false
  }

  private let state: Mutex<State>
  /// Moves after every push, wait, hang-up and let-go, so a test can wait for
  /// what the wire did rather than poll it.
  private let changes = Tally()
  private let journal: WireJournal?
  private let named: String

  public init(room: Room = .unlimited, journal: WireJournal? = nil, named: String = "channel") {
    state = Mutex(State(room: room))
    self.journal = journal
    self.named = named
  }

  // MARK: - What the wire sees

  public func bytes() -> AsyncStream<[UInt8]> {
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream()
    // Publishing the reader and replaying its backlog are one ordered action.
    // A live arrival or EOF must not overtake bytes accepted before subscription.
    state.withLock { state in
      for chunk in state.waiting {
        continuation.yield(chunk)
      }
      state.waiting = []
      state.arriving = continuation
      if state.closed {
        continuation.finish()
      }
    }
    return stream
  }

  public func push(_ bytes: ArraySlice<UInt8>) throws(WireFault) -> Int {
    note("push")
    // The fault is answered rather than thrown from inside the lock: a typed
    // throw does not travel out through `withLock`.
    let (taken, fault): (Int, WireFault?) = state.withLock { state in
      state.attempts += 1
      if state.lets > 0 {
        return (0, .theWireHasBeenLetGo)
      }
      if !state.faults.isEmpty {
        return (0, state.faults.removeFirst())
      }
      if let held = state.held, state.written.count >= held {
        return (0, nil)
      }
      switch state.room {
      case .unlimited:
        state.written.append(contentsOf: bytes)
        return (bytes.count, nil)
      case let .atMost(most):
        let taking = Swift.min(most, bytes.count)
        state.written.append(contentsOf: bytes.prefix(taking))
        return (taking, nil)
      case .none:
        return (0, nil)
      }
    }
    changes.add("changed")
    if let fault {
      throw fault
    }
    return taken
  }

  /// Suspends for one turn of the scheduler and returns, so a write with no
  /// room goes round again, as it would after the real one's wait. A fake that
  /// returned without suspending would let that write spin the executor flat
  /// out, and would prove nothing about a wire whose job is to hold its turn
  /// across this wait: here every other task gets its go first. No clock is
  /// involved, so no test waits on the wall for it.
  public func waitForRoom() async {
    note("wait")
    state.withLock { $0.waits += 1 }
    changes.add("changed")
    await Task.yield()
  }

  public func letGo() async {
    note("letGo")
    state.withLock { state in
      state.lets += 1
      state.closed = true
      state.arriving?.finish()
    }
    changes.add("changed")
  }

  // MARK: - What the test does

  /// Bytes arrive from the far end. Handed before anybody is reading, they are
  /// held rather than lost.
  public func arrive(_ chunk: [UInt8]) {
    state.withLock { state in
      guard !state.closed else { return }
      if let arriving = state.arriving {
        arriving.yield(chunk)
      } else {
        state.waiting.append(chunk)
      }
    }
  }

  /// The far end hangs up.
  public func hangUp() {
    state.withLock { state in
      state.closed = true
      state.arriving?.finish()
    }
    changes.add("changed")
  }

  /// Returns true once `condition` holds of this channel, looking again each
  /// time something pushes, waits or lets go; false if the test is cancelled
  /// first.
  @discardableResult
  public func until(_ condition: (MemoryChannel) -> Bool) async -> Bool {
    await changes.until("changed") { condition(self) }
  }

  /// The far end starts taking bytes again.
  public func makeRoom(_ room: Room = .unlimited) {
    state.withLock { $0.room = room }
  }

  /// Take nothing more once this many bytes are in, until let through.
  ///
  /// This is what holds a large write mid-message for as long as a test needs
  /// it there. Without it the write simply finishes first, and a test meaning
  /// to prove "nothing splices into a reply in flight" proves nothing at all,
  /// because no reply was ever in flight.
  public func hold(after bytes: Int) {
    state.withLock { $0.held = bytes }
  }

  /// The far end starts reading again.
  public func letThrough() {
    state.withLock { $0.held = nil }
  }

  /// The next push fails with this, once.
  public func fail(with fault: WireFault) {
    state.withLock { $0.faults.append(fault) }
  }

  /// How many times anything has tried to push, taken or not.
  public var pushAttempts: Int {
    state.withLock { $0.attempts }
  }

  /// Every byte the wire has pushed, in the order it pushed them.
  public var pushed: [UInt8] {
    state.withLock { $0.written }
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
    state.withLock { $0.waits }
  }

  /// How many times this end was let go.
  public var releases: Int {
    state.withLock { $0.lets }
  }

  private func note(_ what: String) {
    journal?.note("\(named).\(what)")
  }
}
