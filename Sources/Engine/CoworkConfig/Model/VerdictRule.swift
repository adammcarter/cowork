/// How a CLI row's success is judged.
public enum VerdictRule: String, Equatable, Sendable {
  case exitCode = "exit_code"
  case declaredResult = "declared_result"
  case stopReason = "stop_reason"
}
