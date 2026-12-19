/// What a task-run tool made of one call.
public enum TaskAdmission: Sendable {
  /// Answered at once: a refusal, or anything else that started nothing to watch.
  case answered(ToolResult)
  /// Work started. `started` is the answer a plain call would have had, for a
  /// host that could not make a task after all; `watch` runs under the host
  /// task's id and answers once there is something for the caller. A watch
  /// never throws: a lost daemon is an answer that says so. It calls `noted`
  /// once the task can be found by its id, or once it never will be: the host
  /// holds the task's id back from the caller until then. `addsTranscript`
  /// says the work is a new dispatch, so the host's resource list has grown.
  /// `statusLine` names the step and the dispatch it serves, in one short
  /// readable line the host shows while the task works.
  case watching(
    started: ToolResult,
    addsTranscript: Bool,
    statusLine: String,
    watch: @Sendable (_ task: String, _ noted: @escaping @Sendable () -> Void) async -> ToolResult,
  )
}
