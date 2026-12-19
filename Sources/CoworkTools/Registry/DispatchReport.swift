import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport
import Foundation

/// One dispatch as a status or a task's completion reports it: its record,
/// its conversation, and why the task's wait came back.
struct DispatchReport {
  let daemon: any DaemonCalling

  func answer(
    id: DispatchID,
    wait: Waited?,
    fullTask: Bool = false,
  ) async throws -> ToolResult {
    let result = try await ask { .status(request: $0, id: id.value) }
    guard case let .status(record) = result else { return WriteResult.refusal(result) }
    var fields = StatusAnswer.fields(record, fullTask: fullTask)
    let conversation = try await ask { .conversationStatus(request: $0, id: id) }
    switch conversation {
    case let .conversationStatus(view): fields["conversation"] = StatusAnswer.conversation(
        view,
        active: record.ending == nil,
      )
    case let .failed(said) where said.word == ConversationFailure.notConversation.word: break
    default: return WriteResult.refusal(conversation)
    }
    if let wait {
      fields["wait"] = WaitAnswer.fields(wait)
    }
    if fullTask, let task = record.task {
      fields["task"] = nil
      return ToolResult(fields: .object(fields), payloadKey: "task", payload: task)
    }
    return ToolResult(fields: .object(fields))
  }

  private func ask(_ make: (String) -> SessionAsk) async throws -> RegistryResult {
    try Task.checkCancellation()
    return try await daemon.call(make(UUID().uuidString))
  }
}
