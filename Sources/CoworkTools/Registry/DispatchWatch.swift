import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Foundation

// @use-case:tools.sdk-session.a-launch-runs-as-a-task#watch
/// The watch a dispatch's task runs: it notes the task as the watch `kind` it
/// is (a launch, a reply, a resume), then reads the note until the daemon says
/// the dispatch came to something the caller must see — it ended, its worker
/// asked a question, or a turn finished. It watches from `start`: a launch's
/// and a resume's from the dispatch's beginning, a reply's from just past what
/// it delivered. `noted` is called once the note is written, or once it
/// never will be, so the task's id goes out only when a caller can use it.
///
/// It never throws and never stops anything. A daemon it cannot reach ends
/// the watch with an answer that says so; the dispatch runs on.
struct DispatchWatch {
  /// How often the note is read. Well inside the host's own ten-second poll.
  static let lap: Duration = .seconds(2)

  let daemon: any DaemonCalling
  let clock: any Clock<Duration>
  var kind: TaskWatch = .launch
  var start = WatchStart()

  func watch(
    task: String,
    dispatch: DispatchID,
    noted: @Sendable () -> Void = {},
  ) async -> ToolResult {
    defer {
      noted()
    }
    do {
      let note = try await ask { .noteTask(
        request: $0,
        task: task,
        dispatch: dispatch,
        watch: kind,
        start: start,
      ) }
      noted()
      guard case .taskNote = note else { return WriteResult.refusal(note) }
      while true {
        let read = try await ask { .readTask(request: $0, task: task) }
        guard case let .taskNote(note) = read else { return WriteResult.refusal(read) }
        if let answer = try await TaskAnswer.answer(note, daemon: daemon) {
          return answer
        }
        try await clock.sleep(for: Self.lap)
      }
    } catch {
      // A wire that broke, or a task that was cancelled or outlived its
      // session (then nobody reads this): the watch ends, the dispatch runs on.
      return TaskAnswer.lost(dispatch)
    }
  }

  private func ask(_ make: (String) -> SessionAsk) async throws -> RegistryResult {
    try Task.checkCancellation()
    return try await daemon.call(make(UUID().uuidString))
  }
}

// @use-case:end tools.sdk-session.a-launch-runs-as-a-task#watch
