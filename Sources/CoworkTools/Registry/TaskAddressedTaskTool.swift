import CoworkFailures
import CoworkToolKit

/// A tool that runs as a task and takes a dispatch id, served so it takes a
/// task id as well. A refused task id makes no task.
struct TaskAddressedTaskTool: TaskAdmitting, FailureRefusing {
  let inner: any TaskAdmitting
  let resolver: any TaskResolving
  let failures: any FailureReporting

  var name: String {
    inner.name
  }

  var schema: JSON {
    TaskAddressing.schema(inner.schema)
  }

  func call(arguments: JSON) async -> ToolResult {
    switch await TaskAddressing.resolve(
      arguments,
      schema: inner.schema,
      resolver: resolver,
      refusing: self,
    ) {
    case let .arguments(resolved): await inner.call(arguments: resolved)
    case let .refused(answer): answer
    }
  }

  func admit(arguments: JSON) async -> TaskAdmission {
    switch await TaskAddressing.resolve(
      arguments,
      schema: inner.schema,
      resolver: resolver,
      refusing: self,
    ) {
    case let .arguments(resolved): await inner.admit(arguments: resolved)
    case let .refused(answer): .answered(answer)
    }
  }
}
