import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers

public actor MemoryIsolatedHomes: IsolatedHomeProviding {
  public private(set) var prepared: [DispatchID] = []
  public private(set) var removed: [DispatchID] = []

  private var leases: [DispatchID: IsolatedHomeLease] = [:]
  public init() {}

  public func lease(for id: DispatchID) -> IsolatedHomeLease? {
    leases[id]
  }

  public func inherit(_ home: IsolatedHomeLease, for id: DispatchID) -> String {
    leases[id] = home
    return home.path
  }

  public func reclaim(_ home: IsolatedHomeLease) {
    leases = leases.filter { $0.value != home }
  }

  public func prepare(_: any IsolationDescribing, for id: DispatchID) -> String {
    prepared.append(id)
    let path = "/fake/\(id.value)/home"
    leases[id] = IsolatedHomeLease(path: path, device: 1, inode: 1)
    return path
  }

  public func remove(for id: DispatchID) {
    removed.append(id)
    leases[id] = nil
  }
}
