import CoworkFailures
import CoworkToolKit

/// A tool that takes a dispatch id, served so it takes a task id as well.
struct TaskAddressedTool: ToolHandling, FailureRefusing {
  let inner: any ToolHandling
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

  func call(
    arguments: JSON,
    progress: any ProgressReporting,
  ) async -> ToolResult {
    switch await TaskAddressing.resolve(
      arguments,
      schema: inner.schema,
      resolver: resolver,
      refusing: self,
    ) {
    case let .arguments(resolved): await inner.call(arguments: resolved, progress: progress)
    case let .refused(answer): answer
    }
  }
}
