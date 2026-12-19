import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

/// Accepts a chunk but withholds its send's return until the test releases it.
public actor MockHeldProcessOutput: ProcessOutputSending {
  public private(set) var bytes = Data()
  private let started = Suspension()
  private let released = Suspension()

  public init() {}

  public func send(_ bytes: Data, from _: WorkerStream) async -> Bool {
    self.bytes.append(bytes)
    await started.release()
    await released.wait()
    return true
  }

  public func waitUntilSending() async {
    await started.wait()
  }

  public func resume() async {
    await released.release()
  }
}
