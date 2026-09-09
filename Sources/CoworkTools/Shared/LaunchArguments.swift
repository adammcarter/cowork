import CoworkRecords
import CoworkWorkers
import Foundation

enum LaunchArguments {
  static func request(
    _ arguments: ReadArguments,
    context: WriteContext,
    resume: Bool,
  ) throws -> LaunchRequest {
    try WriteArguments.refuse(
      arguments,
      keys: [
        "workers",
        "teardown",
        "acknowledge_changed_backend",
      ],
    )
    try tags(arguments)
    let task = try WriteArguments.text(arguments, "task")
    let intent = try WriteArguments.text(arguments, "intent", maximum: 120)
    let standing = try arguments.string("standing")
    if standing != nil {
      _ = try WriteArguments.text(arguments, "standing")
    }
    var generator = SystemRandomNumberGenerator()
    let id = DispatchID(minting: &generator, at: UInt64(Date().timeIntervalSince1970 * 1000))
    let backend = try arguments.string("backend") ?? ""
    let parts = backend.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    let model = parts.count == 2 ? String(parts[1]) : nil
    if model?.isEmpty == true {
      throw ToolFailure(message: "backend model must not be empty")
    }
    let effort = try arguments.string("effort")
    if effort != nil {
      _ = try WriteArguments.text(arguments, "effort")
    }
    return try LaunchRequest(
      id: id,
      intent: intent,
      origin: Origin(session: context.session),
      invocation: InvocationRequest(
        task: task,
        model: model,
        effort: effort,
        workspace: resume ? nil :
          workspace(arguments),
        hasStandingText: standing != nil,
      ),
      toolServers: servers(arguments),
      standingText: standing,
      conversation: interactive(arguments) ? .streamJSON : nil,
    )
  }

  private static func workspace(_ arguments: ReadArguments) throws -> String? {
    guard let value = arguments.values["workspace"]
    else { throw ToolFailure(message: "workspace is required") }
    if value == .null {
      return nil
    }
    guard let path = value.string, path.hasPrefix("/"), !path.contains("\u{0}") else {
      throw ToolFailure(
        message: "unsupportedWorkspace: supply an absolute path or null; "
          + "provisioning is unavailable",
      )
    }
    return path
  }

  private static func interactive(_ arguments: ReadArguments) throws -> Bool {
    guard let value = arguments.values["interactive"] else { return false }
    guard case let .bool(flag) = value
    else { throw ToolFailure(message: "interactive must be boolean") }
    return flag
  }

  private static func tags(_ arguments: ReadArguments) throws {
    guard let value = arguments.values["tags"] else { return }
    guard let tags = value.array else { throw ToolFailure(message: "tags must be an array") }
    // LaunchRequest has no metadata slot. Empty is representable; labels cannot be silently dropped.
    guard tags.isEmpty
    else {
      throw ToolFailure(message: "unsupportedChoice: launch tags are not retained by LaunchRequest")
    }
  }

  private static func servers(_ arguments: ReadArguments) throws -> [ToolServerRequest] {
    guard let value = arguments.values["tool_servers"] else { return [] }
    guard let entries = value.array
    else { throw ToolFailure(message: "tool_servers must be an array") }
    return try entries.map { entry in
      if let name = entry.string {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw ToolFailure(message: "empty tool server name") }
        return ToolServerRequest(name: name)
      }
      guard let fields = entry.object, Set(fields.keys).isSubset(of: [
        "name",
        "env",
      ]),
        let name = fields["name"]?.string,
        !name.isEmpty
      else {
        throw ToolFailure(
          message: "tool_servers entries name a declared server; command and args are refused",
        )
      }
      var environment: [String: String] = [:]
      if let supplied = fields["env"] {
        guard let values = supplied.object
        else { throw ToolFailure(message: "server env must be an object") }
        for (key, value) in values {
          guard let text = value.string
          else { throw ToolFailure(message: "server env values must be strings") }
          environment[key] = text
        }
      }
      return ToolServerRequest(name: name, environment: environment)
    }
  }
}
