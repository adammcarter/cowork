import CoworkRecords
import CoworkToolKit

// @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#addressing
/// Where an SDK session accepts a task id for a dispatch id: every tool whose
/// schema has an `id` argument. The hand-rolled server never comes here, so
/// its tools and answers stay as they are until the switch.
enum TaskAddressing {
  static let note = "A task id is accepted too, and stands for the dispatch its task watches."

  /// The handlers, each that takes an `id` wrapped to accept a task id.
  static func accepting(
    _ handlers: [any ToolHandling],
    resolver: any TaskResolving,
  ) -> [any ToolHandling] {
    handlers.map { handler in
      guard handler.schema["inputSchema"]["properties"]["id"] != .null else { return handler }
      if let admitting = handler as? any TaskAdmitting {
        return TaskAddressedTaskTool(inner: admitting, resolver: resolver)
      }
      return TaskAddressedTool(inner: handler, resolver: resolver)
    }
  }

  /// The arguments with a task id read as its dispatch id. Arguments the tool
  /// would refuse, and an id that is not a task id, pass through untouched,
  /// so the tool refuses them exactly as before and the daemon is asked
  /// nothing. An unknown task is refused in the daemon's closed words.
  static func resolve(
    _ arguments: JSON,
    schema: JSON,
    resolver: any TaskResolving,
  ) async -> TaskAddressedArguments {
    guard (try? ReadArguments(arguments, schema: schema)) != nil,
          var fields = arguments.object,
          let spelling = fields["id"]?.string,
          let task = TaskID(spelling) else { return .arguments(arguments) }
    switch await resolver.dispatch(watchedBy: task) {
    case let .dispatch(id):
      fields["id"] = .string(id.value)
      return .arguments(.object(fields))
    case let .refused(result):
      return .refused(WriteResult.refusal(result))
    case .unreachable:
      return .refused(ToolResult(failure: "fault", message: "Daemon call failed or was cancelled"))
    }
  }

  /// The schema with its `id` argument saying a task id is accepted.
  static func schema(_ schema: JSON) -> JSON {
    guard var tool = schema.object,
          var input = tool["inputSchema"]?.object,
          var properties = input["properties"]?.object,
          var id = properties["id"]?.object else { return schema }
    let said = id["description"]?.string
    id["description"] = .string(said.map { $0 + " " + note } ?? "A dispatch id. " + note)
    properties["id"] = .object(id)
    input["properties"] = .object(properties)
    tool["inputSchema"] = .object(input)
    return .object(tool)
  }
}

// @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#addressing
