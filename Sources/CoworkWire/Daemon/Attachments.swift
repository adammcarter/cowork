import CoworkRecords
import CoworkWorkers

/// EVERYTHING THIS DAEMON OWES AN ENDING TO, and whether it is on its way out.
///
/// Held by the process rather than by whichever connection happened to start
/// it. A session that hangs up keeps its work; one that reconnects finds it
/// again; a daemon asked to retire waits for it. Three lanes lost forty-five
/// minutes of work on 2026-09-03 to the version where a hang-up shut the
/// session's work down, which had always been what a cowork server dying with
/// its session meant — and stopped being true the moment the daemon landed.
public actor Attachments {
  private var held: [DispatchID: HeldDispatch] = [:]
  private var stated: [String: SessionHello] = [:]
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

  public init() {}

  /// Admission and reservation are one actor turn, before any spawning await.
  public func reserve(_ id: DispatchID, session: String) -> String? {
    if stopping {
      return "cowork is stopping"
    }
    if let retiring {
      return "cowork is retiring: \(retiring)"
    }
    guard held[id] == nil else { return "cowork already holds dispatch \(id.value)" }
    held[id] = HeldDispatch(id: id, session: session)
    pending.insert(id)
    return nil
  }

  public func launched(_ dispatch: HeldDispatch) {
    held[dispatch.id] = dispatch
    resolved(dispatch.id)
  }

  public func launchRefused(_ id: DispatchID) {
    held[id] = nil
    resolved(id)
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
    held[id] = nil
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
  public func attach(_ hello: SessionHello) {
    stated[hello.origin.session] = hello
  }

  public func said(by session: String) -> SessionHello? {
    stated[session]
  }

  public func retire(because reason: String) {
    guard retiring == nil else { return }
    retiring = reason
  }

  /// Retired, and nothing left to finish.
  public var mayLeave: Bool {
    !stopping && retiring != nil && held.isEmpty && !draining && faults.isEmpty
  }
}
