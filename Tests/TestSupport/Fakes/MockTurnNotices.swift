import CoworkContract
import CoworkRecords
import CoworkWorkers

/// Who a live session tells when a turn's awaiting phase is durable: the
/// conversation service, played by a list of the turns it heard of.
public actor MockTurnNotices: TurnNoticing, Changing {
  public nonisolated let changes = Tally()
  public private(set) var turns: [Int] = [] {
    didSet { changes.add("changed") }
  }

  public init() {}

  /// Watches `handle`'s turns, or nil when it is not a session that has any.
  /// It takes the handle's one observer, so a test that also goes through the
  /// conversation service watches the records instead.
  public static func watching(_ handle: any LaunchHandle) async -> MockTurnNotices? {
    guard let observed = handle as? any TurnObserving else { return nil }
    let notices = MockTurnNotices()
    await observed.noticeTurns(with: notices)
    return notices
  }

  public func awaitingInput(_: DispatchID, turn: Int) {
    turns.append(turn)
  }

  /// True once `turn` is durably awaiting input, false if the waiting test
  /// is cancelled first.
  public nonisolated func reached(turn: Int) async -> Bool {
    await until { $0.turns.contains(turn) }
  }
}
