import Darwin

/// WHERE THE KERNEL IS WAITED ON, for everybody, once.
///
/// Swift concurrency has no way to wait for a descriptor. What it has is a
/// suspension, and this is what turns "readable" and "writable" into one: a
/// task asks, parks on a continuation, and is resumed when the kernel says so.
/// One `kqueue`, one thread inside it, for every connection the daemon holds —
/// so a thousand idle sessions cost one thread, where the design this replaces
/// spent one per connection and would have spent the machine.
///
/// That thread is THE exception to the rule that there are no threads here,
/// and it is the only one: nothing runs on it but the wait itself, and every
/// event it sees is handed straight back to the actor.
public actor Readiness: ProcessObserving {
  public static let shared = Readiness()

  /// One wait, parked. Found again by the TOKEN the kernel hands back, never by
  /// the descriptor number: a number is closed and handed to the next
  /// connection, and a wait left parked on the old one must not be woken by
  /// the new owner's bytes — measured 2026-09-07, when a reader nobody had let
  /// go of woke on a reused number and ate a greeting meant for somebody else.
  private struct Parked {
    let waiter: Waiter
    let registration: UInt64
    let continuation: CheckedContinuation<Ready, Never>
  }

  /// One event, as a value that can cross to the actor.
  private struct Fired: Sendable {
    let token: UInt64
    let filter: Int16
    let ident: UInt64
    let data: Int64
  }

  /// What the loop's thread is handed: the queue to wait on, and who to tell.
  private final class LoopContext {
    let queue: Int32
    weak var owner: Readiness?
    init(queue: Int32, owner: Readiness) {
      self.queue = queue
      self.owner = owner
    }
  }

  /// What `waitingCount` is told to as it moves.
  package static let waitingKey = "readiness.waiting"

  private let queue: Int32
  private let exits: any ProcessExitWatching
  private let watcher: (any CountWatching)?
  private var parked: [UInt64: Parked] = [:] {
    didSet {
      watcher?.counted(Self.waitingKey, is: parked.count)
    }
  }

  private var nextWait: UInt64 = 0

  package var waitingCount: Int {
    parked.count
  }

  private var registrations: [UInt64: ReadinessRegistration] = [:]
  /// EVFILT_PROC identifies a pid, never a socket descriptor or SocketIdentity.
  private var processes: [UInt64: Int32] = [:]
  /// Waiters told to stop. A wait asked for AFTER the telling is answered at
  /// once rather than parked: the telling and the asking race, and the loser
  /// must not be a wait that never ends.
  private var forgotten: Set<Waiter> = []
  private var signalled: [Int32: [Int: AsyncStream<Void>.Continuation]] = [:]
  private var nextToken = 0
  private var looping = false

  public init() {
    self.init(watcher: nil)
  }

  /// One whose count of parked waits is told to `watcher` as it moves.
  package init(watching watcher: any CountWatching) {
    self.init(watcher: watcher)
  }

  /// One whose process exits are watched by `exits` rather than the kernel.
  package init(
    watching watcher: any CountWatching,
    exits: any ProcessExitWatching,
  ) {
    self.init(watcher: watcher, exits: exits)
  }

  private init(
    watcher: (any CountWatching)?,
    exits: (any ProcessExitWatching)? = nil,
  ) {
    self.watcher = watcher
    queue = kqueue()
    _ = fcntl(queue, F_SETFD, FD_CLOEXEC)
    self.exits = exits ?? KernelProcessExits(queue: queue)
  }

  /// Suspends until there is something to read, or this waiter is forgotten.
  public func readable(_ descriptor: Int32, as waiter: Waiter) async -> Ready {
    await wait(descriptor, Int16(EVFILT_READ), waiter)
  }

  /// Suspends until there is room to write, or this waiter is forgotten.
  public func writable(_ descriptor: Int32, as waiter: Waiter) async -> Ready {
    await wait(descriptor, Int16(EVFILT_WRITE), waiter)
  }

  /// One NOTE_EXIT registration, consumed by the same kernel loop as sockets.
  /// ESRCH means it exited before registration; no exit status can be recovered.
  public func exit(of pid: Int32, as waiter: Waiter) async -> Ready {
    guard pid > 1 else { return .abandoned }
    return await wait(pid, Int16(EVFILT_PROC), waiter)
  }

  /// Ends this waiter's waits as `.abandoned`, now and for any it asks for
  /// afterwards. Said by whoever owns the descriptor BEFORE closing it: a
  /// closed number is handed out again, and a wait left on it would be a wait
  /// on somebody else's connection.
  public func forget(_ waiter: Waiter) {
    forgotten.insert(waiter)
    stopWaiting(waiter)
  }

  /// Ends this waiter's CURRENT waits as `.abandoned` and nothing more: a later
  /// wait is a new wait. This is what a cancelled task does, so that a waiter
  /// that is reused — a test's far end, say — is not forgotten by a timeout.
  public func stopWaiting(_ waiter: Waiter) {
    let ours = parked.filter { $0.value.waiter == waiter }
    for token in ours.keys {
      resume(token, with: .abandoned)
    }
    /// The knote is left alone. It is one-shot, so it dies when it fires or when
    /// its descriptor is closed — and deleting it by number could delete a
    /// registration the number's NEXT owner has since made.
  }

  /// A forgotten waiter that will never ask again may be released, so the set
  /// of the forgotten does not grow for the life of the daemon.
  public func release(_ waiter: Waiter) {
    forgotten.remove(waiter)
  }

  /// Deliveries of one signal, for as long as the stream is held. The caller
  /// sets the disposition to ignore first — the default for a stop kills the
  /// process before any Swift runs — and the queue still sees every delivery.
  public func signals(_ number: Int32) -> AsyncStream<Void> {
    startLoopIfNeeded()
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    nextToken += 1
    let token = nextToken
    signalled[number, default: [:]][token] = continuation
    var event = kevent64_s(
      ident: UInt64(number),
      filter: Int16(EVFILT_SIGNAL),
      flags: UInt16(EV_ADD | EV_ENABLE),
      fflags: 0,
      data: 0,
      udata: 0,
      ext: (0, 0),
    )
    _ = kevent64(queue, &event, 1, nil, 0, 0, nil)
    continuation.onTermination = { _ in
      Task { await self.stopWatching(number, token) }
    }
    return stream
  }

  // MARK: - Inside

  private func wait(_ descriptor: Int32, _ filter: Int16, _ waiter: Waiter) async -> Ready {
    /// A negative number is not a descriptor; nothing about it will ever be
    /// ready, and a wait on it would be a wait that never ends.
    guard descriptor >= 0, !forgotten.contains(waiter) else { return .abandoned }
    startLoopIfNeeded()
    nextWait += 1
    let token = nextWait
    // Multiple subscribers share ONE knote, because EV_ADD replaces its udata.
    // Match the descriptor's identity as well as its number and filter: a new
    // socket on a reused number must never join or wake an old registration.
    let existing = filter == Int16(EVFILT_PROC)
      ? processes.first { $0.value == descriptor }?.key
      : registrations.first { $0.value.matches(descriptor, filter) }?.key
    let registration = existing ?? token
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Ready, Never>) in
        parked[token] = Parked(
          waiter: waiter,
          registration: registration,
          continuation: continuation,
        )
        guard existing == nil else { return }
        if filter == Int16(EVFILT_PROC) {
          processes[registration] = descriptor
          if let outcome = exits.watch(descriptor, as: registration) {
            resume(token, with: outcome)
          }
          return
        }
        registrations[registration] = ReadinessRegistration(
          descriptor: descriptor,
          filter: filter,
        )
        var event = kevent64_s(
          ident: UInt64(descriptor),
          filter: filter,
          flags: UInt16(EV_ADD | EV_ENABLE | EV_ONESHOT),
          fflags: 0,
          data: 0,
          udata: token,
          ext: (0, 0),
        )
        /// A descriptor the kernel will not watch — closed, or not a thing that
        /// becomes ready — is not a wait that ends; it is a wait nobody should
        /// be in, and it is answered at once.
        if kevent64(queue, &event, 1, nil, 0, 0, nil) < 0 {
          resume(token, with: .abandoned)
        }
      }
    } onCancel: {
      Task { await self.stopWaiting(waiter) }
    }
  }

  private func resume(_ token: UInt64, with outcome: Ready) {
    guard let wait = parked.removeValue(forKey: token) else { return }
    if !parked.values.contains(where: { $0.registration == wait.registration }) {
      registrations[wait.registration] = nil
      processes[wait.registration] = nil
    }
    wait.continuation.resume(returning: outcome)
  }

  private func resumeRegistration(_ token: UInt64) {
    guard let registration = registrations[token], registration.isCurrent else { return }
    resumeSubscribers(token, with: .ready)
  }

  private func resumeSubscribers(_ token: UInt64, with outcome: Ready) {
    let subscribers = parked.filter { $0.value.registration == token }
    for subscriber in subscribers.keys {
      resume(subscriber, with: outcome)
    }
  }

  /// `pid` exited, as watched under `registration`: every wait still on that
  /// registration hears the same status. One for a registration since let go
  /// of, or for another pid, wakes nobody.
  package func processExited(
    _ pid: Int32,
    registration: UInt64,
    status: Int32,
  ) {
    guard processes[registration] == pid else { return }
    resumeSubscribers(registration, with: .exited(status: status))
  }

  private func stopWatching(_ number: Int32, _ token: Int) {
    signalled[number]?.removeValue(forKey: token)
    guard signalled[number]?.isEmpty ?? true else { return }
    signalled[number] = nil
    var event = kevent64_s(
      ident: UInt64(number),
      filter: Int16(EVFILT_SIGNAL),
      flags: UInt16(EV_DELETE),
      fflags: 0,
      data: 0,
      udata: 0,
      ext: (0, 0),
    )
    _ = kevent64(queue, &event, 1, nil, 0, 0, nil)
  }

  private func fired(_ events: [Fired]) {
    for event in events {
      if event.filter == Int16(EVFILT_SIGNAL) {
        for continuation in signalled[Int32(event.ident)]?.values ?? [:].values {
          continuation.yield(())
        }
      } else if event.filter == Int16(EVFILT_PROC) {
        processExited(
          Int32(truncatingIfNeeded: event.ident),
          registration: event.token,
          status: Int32(truncatingIfNeeded: event.data),
        )
      } else {
        // The event's unique registration, never the descriptor number.
        resumeRegistration(event.token)
      }
    }
  }

  private func startLoopIfNeeded() {
    guard !looping else { return }
    looping = true
    /// THE ONE THREAD. It does nothing but sit in `kevent` and hand each batch
    /// of events to the actor; no work of anybody's ever runs on it. A pthread
    /// rather than anything higher, because that is exactly what it is.
    let context = Unmanaged.passRetained(LoopContext(queue: queue, owner: self)).toOpaque()
    var thread: pthread_t?
    guard pthread_create(&thread, nil, Self.entry, context) == 0, let thread else {
      Unmanaged<LoopContext>.fromOpaque(context).release()
      looping = false
      return
    }
    pthread_detach(thread)
  }

  private static let entry: @convention(c) (UnsafeMutableRawPointer)
    -> UnsafeMutableRawPointer? = { raw in
      loop(Unmanaged<LoopContext>.fromOpaque(raw).takeRetainedValue())
      return nil
    }

  private static func loop(_ context: LoopContext) {
    var events = [kevent64_s](repeating: kevent64_s(), count: 64)
    while true {
      let count = kevent64(context.queue, nil, 0, &events, Int32(events.count), 0, nil)
      if count < 0 {
        guard errno == EINTR else { break }
        continue
      }
      let fired = events[..<Int(count)].map { Fired(
        token: $0.udata,
        filter: $0.filter,
        ident: $0.ident,
        data: $0.data,
      ) }
      guard let owner = context.owner else { break }
      Task { await owner.fired(fired) }
    }
  }
}
