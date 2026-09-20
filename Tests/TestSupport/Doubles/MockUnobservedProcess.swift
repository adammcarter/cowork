import CoworkWorkers

/// The predecessor lost its event consumer when it died. The child and its
/// control handle remain real; only delivery to the old launcher is suppressed.
public struct MockUnobservedProcess: ProcessHandle {
  private let process: any ProcessHandle
  public let events = AsyncStream<ProcessEvent> { $0.finish() }

  public init(_ process: any ProcessHandle) {
    self.process = process
  }

  public var pid: Int32 {
    process.pid
  }

  public func stop(gracePeriod: Duration) async {
    await process.stop(gracePeriod: gracePeriod)
  }
}
