/// How a CLI row's answer is found in its stdout.
public enum OutputMode: String, Equatable, Sendable, CaseIterable {
  case raw
  case jsonField = "json_field"
  case streamJSONResult = "stream_json_result"
  case streamJSONSteps = "stream_json_steps"
}
