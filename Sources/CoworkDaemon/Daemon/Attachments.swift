import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// EVERYTHING THIS DAEMON OWES AN ENDING TO, and whether it is on its way out.
///
/// Detached work belongs to the daemon. Attached work belongs to the last live
/// connection of its originating session, including launches still in flight.
public actor Attachments {
  private var held: [DispatchID: HeldDispatch] = [:] {
    didSet { observing.held(held.count) }
  }

  private let observing: any HeldObserving
  private var stated: [String: SessionHello] = [:]
  private var abandoned: Set<DispatchID> = []
  private var connections: [String: Int] = [:]
  public private(set) var inheritanceRefusals: [String] = []

  func refusedInheritance(_ refusals: [RecordStoreFailure]) {
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#greeting-note-worded
    inheritanceRefusals = refusals.map { "cowork: refused to adopt a record — " + $0.said.spoken }
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#greeting-note-worded
  }

  func noteInheritance(_ message: String) {
    inheritanceRefusals.append(message)
  }

  private var faults: [DispatchID: SettlementFault] = [:]
  private var draining = false
  /// Once set, this daemon takes no new sessions and no new work, and leaves
  /// when the last thing it holds has an ending. Never unset: retirement is a
  /// decision, and a daemon that changed its mind would be one nobody waiting
  /// on it could reason about.
  public private(set) var retiring: String?

  public private(set) var stopping = false
  private var pending: Set<DispatchID> = []
  private var dispatchWaiters: [DispatchID: [CheckedContinuation<Void, Never>]] = [:]
  private var launches: [CheckedContinuation<Void, Never>] = []
  /// A labelled session's last hang-up waits this long before its attached
  /// workers are stopped, so a reconnect is not an exit.
  private let clock: any Clock<Duration>
  private let grace: Duration
  private var graces: [String: Task<Void, Never>] = [:]

  public init(
    clock: any Clock<Duration> = ContinuousClock(),
    grace: Duration = .seconds(30),
    observing: any HeldObserving = UnobservedHolding(),
  ) {
    self.clock = clock
    self.grace = grace
    self.observing = observing
  }

  /// Admission and reservation are one actor turn, before any spawning await.
  public func reserve(_ id: DispatchID, session: String) -> DaemonRefusal? {
    if stopping {
      return .stopping
    }
    if let retiring {
      return .retiring(retiring)
    }
    guard held[id] == nil else { return .alreadyHeld(id) }
    // A pending launch is tracked as attached until the launch says otherwise:
    // detach marks it abandoned, and `launched` honours that only for a worker
    // that really is attached.
    held[id] = HeldDispatch(id: id, session: session, attached: true)
    pending.insert(id)
    return nil
  }

  public func launched(_ dispatch: HeldDispatch) async {
    held[dispatch.id] = dispatch
    resolved(dispatch.id)
    let left = abandoned.remove(dispatch.id) != nil
    if dispatch.attached, left {
      await dispatch.handle?.sessionDetached()
    }
  }

  /// Adoption may continue during retirement, but never cross a stop's snapshot.
  func reserveInheritance(_ record: Record) -> Bool {
    guard !stopping, held[record.id] == nil else { return false }
    held[record.id] = HeldDispatch(id: record.id, session: record.origin.session)
    pending.insert(record.id)
    return true
  }

  public func launchRefused(_ id: DispatchID) {
    abandoned.remove(id)
    let session = held.removeValue(forKey: id)?.session
    resolved(id)
    if let session {
      forgetIfUnused(session)
    }
  }

  public func beginStop() {
    stopping = true
  }

  public func launchesComplete() async {
    guard !pending.isEmpty else { return }
    await withCheckedContinuation { launches.append($0) }
  }

  public func launchComplete(_ id: DispatchID) async {
    guard pending.contains(id) else { return }
    await withCheckedContinuation { dispatchWaiters[id, default: []].append($0) }
  }

  public func isLaunching(_ id: DispatchID) -> Bool {
    pending.contains(id)
  }

  private func resolved(_ id: DispatchID) {
    pending.remove(id)
    for waiter in dispatchWaiters.removeValue(forKey: id) ?? [] {
      waiter.resume()
    }
    guard pending.isEmpty else { return }
    let waiting = launches
    launches = []
    for waiter in waiting {
      waiter.resume()
    }
  }

  public func take(_ dispatch: HeldDispatch) {
    held[dispatch.id] = dispatch
  }

  public func finished(_ id: DispatchID) {
    guard faults[id] == nil, !pending.contains(id) else { return }
    if let session = held.removeValue(forKey: id)?.session {
      forgetIfUnused(session)
    }
  }

  func faulted(_ id: DispatchID, with fault: SettlementFault) {
    faults[id] = fault
  }

  var settlementFault: SettlementFault? {
    faults.min { $0.key.value < $1.key.value }?.value
  }

  func beginDrain() {
    draining = true
  }

  public func holding(_ id: DispatchID) -> HeldDispatch? {
    held[id]
  }

  /// Everything, for a drain. Ordered by id so a drain is repeatable.
  public var everything: [HeldDispatch] {
    held.values.sorted { $0.id.value < $1.id.value }
  }

  public var liveCount: Int {
    held.count
  }

  /// One session's own live work, and only its own.
  public func live(for session: String) -> [DispatchID] {
    held.values.filter { $0.session == session }.map(\.id).sorted { $0.value < $1.value }
  }

  /// What a session said about itself when it attached, kept as it was said.
  /// A retiring daemon attaches nobody: false, and nothing is kept. Decided
  /// here, in the same actor as `retireIfAlone`, so a session cannot attach
  /// between that decision and the retirement it makes.
  @discardableResult
  public func attach(_ hello: SessionHello) -> Bool {
    guard retiring == nil else { return false }
    stated[hello.origin.session] = hello
    connections[hello.origin.session, default: 0] += 1
    // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#a-returning-label-ends-the-grace
    graces.removeValue(forKey: hello.origin.session)?.cancel()
    // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#a-returning-label-ends-the-grace
    return true
  }

  public func detach(_ session: String) async {
    let remaining = (connections[session] ?? 0) - 1
    connections[session] = remaining > 0 ? remaining : nil
    guard remaining <= 0 else { return }
    // The daemon stop owns durable decision-before-signal ordering for its snapshot.
    guard !stopping else { return }
    // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#a-labelled-hang-up-waits-out-the-grace
    if stated[session]?.isLabelled == true,
       held.values.contains(where: { $0.session == session && $0.attached })
    {
      beginGrace(for: session, on: clock)
      return
    }
    // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#a-labelled-hang-up-waits-out-the-grace
    await stopAttached(of: session)
  }

  /// The deadline is taken in this actor turn, so a clock turned before the
  /// timer has parked still counts against it.
  private func beginGrace<C: Clock>(
    for session: String,
    on clock: C,
  ) where C.Duration == Duration {
    let deadline = clock.now.advanced(by: grace)
    graces.removeValue(forKey: session)?.cancel()
    graces[session] = Task {
      do { try await clock.sleep(until: deadline, tolerance: nil) } catch { return }
      await self.graceRanOut(for: session)
    }
  }

  private func graceRanOut(for session: String) async {
    guard !Task.isCancelled, graces.removeValue(forKey: session) != nil,
          connections[session] == nil, !stopping else { return }
    await stopAttached(of: session)
  }

  private func stopAttached(of session: String) async {
    let workers = held.values.filter { $0.session == session && $0.attached }
    abandoned.formUnion(workers.filter { pending.contains($0.id) }.map(\.id))
    await withTaskGroup(of: Void.self) { group in
      for worker in workers {
        group.addTask { await worker.handle?.sessionDetached() }
      }
    }
    forgetIfUnused(session)
  }

  private func forgetIfUnused(_ session: String) {
    guard connections[session] == nil,
          !held.values.contains(where: { $0.session == session }) else { return }
    stated[session] = nil
  }

  public func said(by session: String) -> SessionHello? {
    stated[session]
  }

  public func retire(because reason: String) {
    guard retiring == nil else { return }
    retiring = reason
  }

  // @use-case:daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#one-decision
  /// Retires when the asker's is the one connection attached, in one actor
  /// turn with every attach. False, and nothing changes, when any other is.
  public func retireIfAlone(because reason: String) -> Bool {
    guard retiring == nil else { return true }
    guard connections.values.reduce(0, +) <= 1 else { return false }
    retiring = reason
    return true
  }

  // @use-case:end daemon.departure.a-daemon-asked-to-retire-retires-only-when-alone#one-decision

  /// Retired, and nothing left to finish.
  public var mayLeave: Bool {
    !stopping && retiring != nil && held.isEmpty && !draining && faults.isEmpty
  }
}
