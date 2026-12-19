import CoworkContract
import CoworkToolKit

// @use-case:tools.sdk-session.a-launch-runs-as-a-task#admit
extension WriteContext {
  /// The part of a task-run call its caller waits for: `operation` validates
  /// and does the work (a launch, a reply, a resume) and names the dispatch to
  /// watch and where its watch starts. A refusal, or work that names nothing
  /// to watch, is answered as a plain call answers it and makes no task;
  /// otherwise the dispatch is watched as `kind` under the host task's id.
  func admit(
    _ arguments: JSON,
    schema: JSON,
    watching kind: TaskWatch,
    operation: @Sendable (ReadArguments) async throws -> Admitted,
  ) async -> TaskAdmission {
    let admitted: Admitted
    do {
      admitted = try await operation(ReadArguments(arguments, schema: schema))
    } catch {
      return await .answered(refuse(error))
    }
    guard let dispatch = admitted.watched else { return .answered(admitted.answer) }
    let watch = DispatchWatch(daemon: daemon, clock: clock, kind: kind, start: admitted.start)
    let words = TaskStatusWords(
      kind: kind,
      dispatch: dispatch,
      backend: admitted.backend,
      predecessor: admitted.predecessor,
    )
    return .watching(
      started: admitted.answer,
      addsTranscript: kind.startsDispatch,
      statusLine: words.line,
    ) { task, noted in
      await watch.watch(task: task, dispatch: dispatch, noted: noted)
    }
  }
}

// @use-case:end tools.sdk-session.a-launch-runs-as-a-task#admit
