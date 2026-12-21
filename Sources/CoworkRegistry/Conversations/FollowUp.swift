import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers

/// A fresh dispatch routed through the ordinary launcher, never a revived predecessor.
public struct FollowUp: Sendable {
  public let inheritanceProven: Bool
  public let row: String
  public let request: LaunchRequest

  public init(row: String, request: LaunchRequest, inheritanceProven: Bool = false) {
    self.inheritanceProven = inheritanceProven
    self.row = row
    self.request = request
  }
}

public extension RecordStoring {
  func followUp(
    _ predecessor: DispatchID,
    request: LaunchRequest,
    configuration: (any ConfigurationDescribing)? = nil,
    fingerprints: any BackendFingerprinting = backendFingerprinter(),
    allowUnproven: Bool = false,
  )
    async throws(ConversationFailure) -> FollowUp
  {
    guard predecessor != request.id else { throw .sameDispatch }
    guard !request.invocation.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !request.invocation.task.contains("\u{0}"),
          request.invocation.task.utf8.count <= 65536 else { throw .invalidInput }
    let record: Record
    do {
      guard let found = try await read(predecessor) else { throw ConversationFailure.unknown }
      record = found
    } catch let failure as ConversationFailure { throw failure
    } catch let failure as RecordStoreFailure { throw .storage(failure) } catch {
      throw .storage(.unreadable(
        predecessor,
        "predecessor read failed",
      ))
    }
    guard record.ending != nil else { throw .predecessorRunning }
    guard let handle = record.continuation, ResumeHandle.isUsable(handle),
          !handle.contains("\u{0}") else { throw .noContinuation }
    try await checkIsolatedHome(record, for: request.id)
    let acknowledged = try record.checkInheritance(
      configuration: configuration,
      fingerprints: fingerprints,
      acknowledgement: request.acknowledgeChangedBackend,
      allowUnproven: allowUnproven,
    )
    return FollowUp(
      row: record.backend,
      request: request.inheriting(
        record,
        handle: handle,
        proven: record.launchFacts != nil && configuration != nil,
        acknowledged: acknowledged,
      ),
      inheritanceProven: record.launchFacts != nil && configuration != nil,
    )
  }
}

private extension RecordStoring {
  func checkIsolatedHome(_ record: Record, for id: DispatchID) async throws(ConversationFailure) {
    guard let home = record.launchFacts?.isolatedHome else { return }
    guard record.completion != nil else { throw .predecessorRunning }
    do {
      _ = try await isolatedHomes(root: workspaceRoot?.deletingLastPathComponent())
        .inherit(home, for: id)
    } catch { throw .launchRefused }
  }
}
