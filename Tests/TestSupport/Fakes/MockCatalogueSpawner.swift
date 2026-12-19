import CoworkWorkers

public actor MockCatalogueSpawner: ProcessSpawning {
  public let process = MockCatalogueProcess()
  public private(set) var specs: [ProcessSpec] = []
  public init() {}
  public func spawn(_ spec: ProcessSpec) -> any ProcessHandle {
    specs.append(spec)
    return process
  }
}
