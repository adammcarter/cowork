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
    return try await DispatchReport(daemon: daemon).answer(
      id: id,
      wait: nil,
      fullTask: arguments.string("detail") == "with_full_task",
    )
  }
}
