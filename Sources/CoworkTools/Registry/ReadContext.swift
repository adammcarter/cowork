import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport
import Foundation

actor ReadContext {
  let daemon: any DaemonCalling
  let session: String
  let cursors = ReadCursors()

  init(daemon: any DaemonCalling, session: String) {
    self.daemon = daemon
    self.session = session
  }

  func call(name: String, arguments: JSON) async -> ToolResult {
    do {
      switch name {
      case "dispatch_status": return try await status(ReadArguments(
          arguments,
          schema: StatusSchema.value,
        ))
      case "dispatch_wait": return try await wait(ReadArguments(
          arguments,
          schema: WaitSchema.value,
        ))
      case "dispatch_list": return try await list(ReadArguments(
          arguments,
          schema: ListSchema.value,
        ))
      case "dispatch_tags": return try await tags(ReadArguments(
          arguments,
          schema: TagsSchema.value,
        ))
      default: throw ToolFailure(message: "Unknown read tool")
      }
    } catch let failure as ToolFailure { return failure.result } catch { return ToolResult(
      failure: "fault",
      message: "Daemon read failed",
    ) }
  }

  func ask(_ make: (String) -> SessionAsk) async throws -> RegistryResult {
    try Task.checkCancellation()
    return try await daemon.call(make(UUID().uuidString))
  }

  private func status(_ arguments: ReadArguments) async throws -> ToolResult {
    let id = try arguments.identifier()
    try arguments.statusDetail()
    return try await report(
      id: id,
      wait: nil,
      fullTask: arguments.string("detail") == "with_full_task",
    )
  }

  private func wait(_ arguments: ReadArguments) async throws -> ToolResult {
    let id = try arguments.identifier()
    let milliseconds = try arguments.milliseconds()
    let result = try await ask { .wait(request: $0, id: id.value, milliseconds: milliseconds) }
    guard case let .waited(waited) = result else { return RegistryFailure.result(result) }
    if let refusal = WaitAnswer.failure(waited) {
      return refusal
    }
    return try await report(id: id, wait: waited)
  }

  private func report(
    id: DispatchID,
    wait: Waited?,
    fullTask: Bool = false,
  ) async throws -> ToolResult {
    let result = try await ask { .status(request: $0, id: id.value) }
    guard case let .status(record) = result else { return RegistryFailure.result(result) }
    var fields = StatusAnswer.fields(record, fullTask: fullTask)
    let conversation = try await ask { .conversationStatus(request: $0, id: id) }
    switch conversation {
    case let .conversationStatus(view): fields["conversation"] = StatusAnswer.conversation(
        view,
        active: record.ending == nil,
      )
    case .conversationRefused(.notConversation): break
    default: return RegistryFailure.result(conversation)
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
}
