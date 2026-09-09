import CoworkConfig

/// A real shell behind the process protocol, with each turn released by a file.
public enum ResumeTurnShell {
  public static func row(root: String, codex: Bool) -> CLI {
    var row = LaunchStage.minimalRow()
    row.executable = "/bin/sh"
    row.output = .streamJSONResult
    row.continuationField = codex ? "thread_id" : "session_id"
    let frames = codex
      ? #"printf '%s\n' '{"type":"thread.started","thread_id":"resume-proof"}' "#
      + #"'{"type":"turn.started"}' "#
      + #""{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\","#
      + #"\"text\":\"$answer\"}}" "#
      + #"'{"type":"turn.completed"}'"#
      : #"printf '%s\n' "{\"type\":\"result\",\"subtype\":\"success\","#
      + #"\"is_error\":false,\"session_id\":\"resume-proof\",\"result\":\"$answer\"}""#
    row.session = Session(
      protocolName: .streamJSON,
      args: [
        "-c",
        #"turn=1; answer=READY; if [ "$#" -gt 0 ]; then "#
          + #"test "$1" = resume-proof || exit 1; turn=2; answer=APPLE; fi; "#
          + "while [ ! -f '" + root + #"'/release-"$turn" ]; do /bin/sleep 0.01; done; "# + frames,
        "driver",
      ],
      resumeArgs: [
        "{resume}",
        "{task}",
      ],
      driver: "resume-per-turn",
    )
    return row
  }
}
