/// Where a CLI row's task goes.
public enum TaskDelivery: String, Equatable, Sendable, CaseIterable {
  /// `{task}` is one whole element of `args`.
  case argv
  /// The task is written to stdin as it is.
  case stdinRaw = "stdin_raw"
  /// The task is written to stdin as one stream-json user message.
  case stdinJSONStreamUser = "stdin_json_stream_user"
}
