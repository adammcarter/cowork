import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Foundation

struct WriteContext: Sendable {
  let clock: any Clock<Duration>
  let daemon: any DaemonCalling
  let session: String
  let worker: String?
  /// Told when the client that would read this call's answer has gone.
  let hangUp: (any HangUpNoticing)?
  let outputCursors = OutputCursors()
  let questions = ChildQuestions()
  init(
    daemon: any DaemonCalling,
    session: String,
    worker: String? = nil,
    clock: any Clock<Duration> = ContinuousClock(),
    hangUp: (any HangUpNoticing)? = nil,
  ) {
    self.hangUp = hangUp
    self.clock = clock
    self.daemon = daemon
    self.session = session
    self.worker = worker
  }

  func perform(
    _ arguments: JSON,
    schema: JSON,
    operation: @Sendable (ReadArguments) async throws -> ToolResult,
  ) async
    -> ToolResult
  {
    do { return try await operation(ReadArguments(arguments, schema: schema))
    } catch let failure as ToolFailure { return failure.result } catch { return ToolResult(
      failure: "fault",
      message: "Daemon call failed or was cancelled",
    ) }
  }

  func ask(_ make: (String) -> SessionAsk) async throws -> RegistryResult {
    try Task.checkCancellation()
    return try await daemon.call(make(UUID().uuidString))
  }

  func childID() throws -> DispatchID {
    guard let worker,
          let id = DispatchID(worker)
    else { throw ToolFailure(message: "worker.identity_missing: COWORK_DISPATCH_ID") }
    return id
  }

  func conversation(
    _ command: ConversationCommand,
    id: DispatchID,
  ) async throws -> ConversationJournal {
    let result = try await ask { .conversation(request: $0, id: id, command: command) }
    guard case let .conversation(journal) = result
    else { throw WriteResult.failure(result) }
    return journal
  }
}
