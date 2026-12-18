import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation

// @use-case:tools.sdk-session.only-tasks-cancel-stops-a-launch#stop
extension ToolSession {
  /// Stops the dispatch a task watches, as `dispatch_cancel` would — the
  /// session that started it, and only that one — then writes the task down
  /// as cancelled. A watch that found the ending first has already written it
  /// down; the worker is stopped either way.
  func stopWork(watchedBy id: String) async -> WorkStop {
    do {
      let read = try await daemon.call(.readTask(request: UUID().uuidString, task: id))
      guard case let .taskNote(note) = read else { return .refused(Self.words(read)) }
      let cancelled = try await daemon.call(.cancelCorrelated(
        request: UUID().uuidString,
        id: note.dispatch,
      ))
      guard case .status = cancelled else { return .refused(Self.words(cancelled)) }
      _ = try await daemon.call(.endTask(
        request: UUID().uuidString,
        task: id,
        progress: .cancelled,
      ))
      return .stopped
    } catch {
      return .refused("daemon.unreachable: nothing was stopped")
    }
  }

  private static func words(_ result: RegistryResult) -> String {
    let text = WriteResult.refusal(result).value["content"][0]["text"].string ?? "refused"
    return text.hasPrefix("refused: ") ? String(text.dropFirst(9)) : text
  }
}

// @use-case:end tools.sdk-session.only-tasks-cancel-stops-a-launch#stop
