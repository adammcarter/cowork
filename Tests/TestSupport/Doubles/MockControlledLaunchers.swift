import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation

public actor MockControlledLaunchers: LauncherMaking, Launching, Changing {
  public nonisolated let changes = Tally()
  private let returnGate: Suspension
  public nonisolated let launchGate: Suspension
  private let records: any RecordStoring
  private let cancellation: Suspension
  private let refuses: Bool
  public private(set) var requests: [LaunchRequest] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var handles: [MockControlledLaunch] = [] {
    didSet { changes.add("changed") }
  }

  public init(
    records: any RecordStoring,
    launchGate: Suspension = Suspension(open: true),
    cancellation: Suspension = Suspension(open: true),
    returnGate: Suspension = Suspension(open: true),
    refuses: Bool = false,
  ) {
    self.records = records
    self.returnGate = returnGate
    self.launchGate = launchGate
    self.cancellation = cancellation
    self.refuses = refuses
  }

  public func launcher(
    for configuration: any ConfigurationDescribing,
    credentials: any Credentials,
  ) -> any Launching {
    self
  }

  public func launch(
    _ request: LaunchRequest,
    as row: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    requests.append(request)
    await launchGate.wait()
    if refuses {
      throw .noSuchRow(row)
    }
    do {
      try await records.create(Record(
        id: request.id,
        backend: row,
        intent: request.intent,
        origin: request.origin,
        startedAt: Date(),
      ))
    } catch { throw .unwritable(path: "record", reason: "\(error)") }
    let handle = MockControlledLaunch(id: request.id, cancellation: cancellation)
    handles.append(handle)
    await returnGate.wait()
    return handle
  }
}
