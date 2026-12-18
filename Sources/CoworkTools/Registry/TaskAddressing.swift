import CoworkFailures
import CoworkRecords
import CoworkToolKit

// @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#addressing
/// Where an SDK session accepts a task id for a dispatch id: every tool whose
/// schema has an `id` argument.
enum TaskAddressing {
  static let note = "That is \(DispatchID.prefix) and \(DispatchID.bodyLength) letters and digits, "
    + "the dispatch-id of a cowork answer. The task id cowork answered a launch with is accepted "
    + "too, and stands for the dispatch its task watches; a host's own id for its background task "
    + "is neither."

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#wanted
  /// What a refusal of an id in neither grammar says after the tool's own
  /// word, so a caller holding its host's own handle can call again at once.
  static let wanted = [
    "id takes a dispatch id, \(DispatchID.prefix) and \(DispatchID.bodyLength) letters and "
      + "digits, as in the dispatch-id field of a cowork answer, or the task id cowork answered "
      + "a launch with.",
    "A host's own id for its background task is neither, and cowork never sees it; "
      + "dispatch_list with scope session lists this session's dispatch ids.",
  ]
  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#wanted

  /// The handlers, each that takes an `id` wrapped to accept a task id.
  static func accepting(
    _ handlers: [any ToolHandling],
    resolver: any TaskResolving,
    failures: any FailureReporting = SessionFailureLines(),
  ) -> [any ToolHandling] {
    handlers.map { handler in
      guard handler.schema["inputSchema"]["properties"]["id"] != .null else { return handler }
      if let admitting = handler as? any TaskAdmitting {
        return TaskAddressedTaskTool(inner: admitting, resolver: resolver, failures: failures)
      }
      return TaskAddressedTool(inner: handler, resolver: resolver, failures: failures)
    }
  }

  /// The arguments with a task id read as its dispatch id. Arguments the tool
  /// would refuse, and a dispatch id, pass through untouched, so the tool
  /// answers them exactly as before. An id that is neither is refused with the
  /// tool's own word and which id cowork wants, and the daemon is asked
  /// nothing. An unknown task is refused in the daemon's closed words, and a
  /// daemon that could not be asked by the word for why.
  static func resolve(
    _ arguments: JSON,
    schema: JSON,
    resolver: any TaskResolving,
    refusing: any FailureRefusing,
  ) async -> TaskAddressedArguments {
    guard let read = try? ReadArguments(arguments, schema: schema),
          var fields = arguments.object,
          let spelling = fields["id"]?.string else { return .arguments(arguments) }
    guard let task = TaskID(spelling) else {
      return refusal(ofNeither: read).map(TaskAddressedArguments.refused) ?? .arguments(arguments)
    }
    switch await resolver.dispatch(watchedBy: task) {
    case let .dispatch(id):
      fields["id"] = .string(id.value)
      return .arguments(.object(fields))
    case let .refused(result):
      return .refused(WriteResult.refusal(result))
    case let .unreachable(error):
      return await .refused(refusing.refuse(error))
    }
  }

  // @use-case:tools.sdk-session.every-answer-names-the-id-cowork-wants#neither
  /// The tool's own refusal of an id that is neither a dispatch id nor a task
  /// id, followed by which id cowork wants; nil when the tool takes the id.
  private static func refusal(ofNeither read: ReadArguments) -> ToolResult? {
    do {
      _ = try read.identifier()
      return nil
    } catch let failure as ToolFailure {
      return ToolResult(failure: failure.kind, lines: [failure.message] + wanted)
    } catch {
      return nil
    }
  }

  // @use-case:end tools.sdk-session.every-answer-names-the-id-cowork-wants#neither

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
