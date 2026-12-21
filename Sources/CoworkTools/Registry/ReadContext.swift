import CoworkContract
import CoworkFailures
import CoworkToolKit
import CoworkTransport
import Foundation

actor ReadContext: FailureRefusing {
  let daemon: any DaemonCalling
  let session: String
  let failures: any FailureReporting
  let cursors = ReadCursors()

  init(
    daemon: any DaemonCalling,
    session: String,
    failures: any FailureReporting = SessionFailureLines(),
  ) {
    self.daemon = daemon
    self.session = session
    self.failures = failures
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
      default: throw ToolFailure(.toolUnknown, "Unknown read tool")
      }
    } catch {
      return await refuse(error)
    }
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
      // @use-case:tools.child.a-parent-reads-a-long-question-whole#detail
      fullQuestion: arguments.string("detail") == "with_full_question",
      // @use-case:end tools.child.a-parent-reads-a-long-question-whole#detail
      // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#numbers
      question: arguments.counter("question"),
      message: arguments.counter("message"),
      // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#numbers
    )
  }
}
