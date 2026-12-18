/// A tool whose answer is a watch on work it starts, run as a host task.
///
/// `admit` does the part of the call a caller waits for: it validates the
/// arguments and starts the work. A refusal is an ordinary answer and makes no
/// task; work that started is watched until it needs its caller. A session
/// that does not run tasks calls `call(arguments:)` as it always has.
public protocol TaskAdmitting: ToolHandling {
  func admit(arguments: JSON) async -> TaskAdmission
}
