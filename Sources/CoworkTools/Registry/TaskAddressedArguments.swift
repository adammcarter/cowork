import CoworkToolKit

/// A call's arguments once any task id in them is read as its dispatch: the
/// arguments to call with, or the answer that refuses the call.
enum TaskAddressedArguments: Sendable {
  case arguments(JSON)
  case refused(ToolResult)
}
