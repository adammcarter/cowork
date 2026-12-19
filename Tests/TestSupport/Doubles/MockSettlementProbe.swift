import CoworkContract
import CoworkRecords
import CoworkWorkers

/// What a settlement watcher was actually told.
public actor MockSettlementProbe: SettlementWatching, Changing {
  public nonisolated let changes = Tally()
  public private(set) var endings: [Ending] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var faults: [SettlementFault] = [] {
    didSet { changes.add("changed") }
  }

  public init() {}

  public func settling(_: DispatchID) {}

  public func faulted(_: DispatchID, with fault: SettlementFault) {
    faults.append(fault)
  }

  public func settled(_: DispatchID, with ending: Ending) {
    endings.append(ending)
  }
}
