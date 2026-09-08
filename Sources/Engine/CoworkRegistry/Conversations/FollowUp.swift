import CoworkRecords
import CoworkWorkers

/// A fresh dispatch routed through the ordinary launcher, never a revived predecessor.
public struct FollowUp: Sendable {
  public let row: String
  public let request: LaunchRequest

  public init(row: String, request: LaunchRequest) {
    self.row = row
    self.request = request
  }
}

public extension RecordStoring {
  func followUp(_ predecessor: DispatchID, request: LaunchRequest)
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
    guard let handle = record.continuation, !handle.isEmpty,
          !handle.contains("\u{0}") else { throw .noContinuation }
    return FollowUp(row: record.backend, request: LaunchRequest(
      id: request.id,
      intent: request.intent,
      origin: request.origin,
      invocation: InvocationRequest(
        task: request.invocation.task,
        model: request.invocation.model,
        effort: request.invocation.effort,
        workspace: request.invocation.workspace,
        resume: handle,
        hasStandingText: request.invocation.hasStandingText,
      ),
      provider: request.provider,
      toolServers: request.toolServers,
      standingText: request.standingText,
      workspaceProvisioned: request.workspaceProvisioned,
    ))
  }
}
