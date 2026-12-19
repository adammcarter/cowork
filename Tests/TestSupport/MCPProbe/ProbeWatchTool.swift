import CoworkToolKit

/// A tool that runs as a task watching the probe's one dispatch: it answers
/// once the session has listed its dispatches, so the task lives across one
/// read of the dispatch running and ends before the read that finds it ended.
struct ProbeWatchTool: TaskAdmitting {
  let daemon: ProbeDaemon

  var name: String {
    "probe_watch"
  }

  var schema: JSON {
    ["name": "probe_watch", "inputSchema": ["type": "object"]]
  }

  func call(arguments _: JSON) -> ToolResult {
    started
  }

  func admit(arguments _: JSON) -> TaskAdmission {
    .watching(started: started, addsTranscript: false, statusLine: "probe") { [daemon] _, noted in
      noted()
      await daemon.listed()
      return ToolResult(fields: ["id": .string(ProbeDaemon.dispatch.value), "state": "timed_out"])
    }
  }

  private var started: ToolResult {
    ToolResult(fields: ["id": .string(ProbeDaemon.dispatch.value), "state": "running"])
  }
}
