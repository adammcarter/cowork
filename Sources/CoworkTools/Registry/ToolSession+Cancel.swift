import CoworkDaemon
import CoworkFailures
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation

// @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#stop
extension ToolSession {
  /// Stops the dispatch a task watches, then writes the task down as
  /// cancelled. Holding the task id is enough (D6), so a session that
  /// reconnected under a new label can still stop it; `dispatch_cancel` keeps
  /// its ownership check. A watch that found the ending first has already
  /// written it down; the worker is stopped either way.
  func stopWork(watchedBy id: String) async -> WorkStop {
    do {
      let read = try await daemon.call(.readTask(request: UUID().uuidString, task: id))
      guard case .taskNote = read else { return .refused(Self.words(read)) }
      let cancelled = try await daemon.call(.stopTask(request: UUID().uuidString, task: id))
      guard case .status = cancelled else { return .refused(Self.words(cancelled)) }
      _ = try await daemon.call(.endTask(
        request: UUID().uuidString,
        task: id,
        progress: .cancelled,
      ))
      return .stopped
    } catch {
      let failure = naming(error)
      await writeDown(failure)
      return .refused(failure.said.spoken)
    }
  }

  /// The daemon's own word for why nothing was stopped.
  private static func words(_ result: RegistryResult) -> String {
    guard case let .failed(said) = result
    else { return SessionFailure.unexpectedAnswer.said.spoken }
    return said.spoken
  }
}

// @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#stop
