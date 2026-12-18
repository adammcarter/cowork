import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import Foundation

// @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#resolve
/// Reads a task's note through the daemon. The read is the one a host's
/// `tasks/get` makes; it carries no ownership of its own, so what is done to
/// the dispatch afterwards keeps whatever check that ask has.
struct TaskNoteResolver: TaskResolving {
  let daemon: any DaemonCalling

  func dispatch(watchedBy task: TaskID) async -> TaskResolution {
    let read: RegistryResult
    do {
      read = try await daemon.call(.readTask(request: UUID().uuidString, task: task.value))
    } catch {
      return .unreachable(error)
    }
    guard case let .taskNote(note) = read else { return .refused(read) }
    return .dispatch(note.dispatch)
  }
}

// @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#resolve
