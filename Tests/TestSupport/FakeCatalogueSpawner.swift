import CoworkWorkers

public actor FakeCatalogueSpawner: ProcessSpawning {
  public let process = FakeCatalogueProcess()
  public private(set) var specs: [ProcessSpec] = []
  public init() {}
  public func spawn(_ spec: ProcessSpec) -> any ProcessHandle {
    specs.append(spec)
    return process
  }
}
