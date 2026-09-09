import CoworkConfig
import CoworkRecords
import CoworkWorkers

public actor MemoryIsolatedHomes: IsolatedHomeProviding {
  public private(set) var prepared: [DispatchID] = []
  public private(set) var removed: [DispatchID] = []

  public init() {}

  public func prepare(_: any IsolationDescribing, for id: DispatchID) -> String {
    prepared.append(id)
    return "/fake/\(id.value)/home"
  }

  public func remove(for id: DispatchID) {
    removed.append(id)
  }
}
