import CoworkConfig
import CoworkRecords
import CoworkToolKit
import CoworkWorkers
import Foundation

enum LaunchArguments {
  static func request(
    _ arguments: ReadArguments,
    context: WriteContext,
    resume: Bool,
  ) throws -> LaunchRequest {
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
    let model = parts.count == 2 ? String(parts[1]) : try arguments.string("model")
    if model?.isEmpty == true {
      throw ToolFailure(message: "backend model must not be empty")
    }
    let effort = try arguments.string("effort")
    if effort != nil {
      _ = try WriteArguments.text(arguments, "effort")
    }
    let request = try LaunchRequest(
      id: id,
      intent: intent,
      origin: Origin(session: context.session),
      invocation: InvocationRequest(
        task: task,
        model: model,
        effort: effort,
        workspace: workspace(arguments, required: !resume),
        hasStandingText: standing != nil,
      ),
      toolServers: servers(arguments),
      standingText: standing,
      conversation: interactive(arguments) ? .streamJSON : nil,
      tags: tags(arguments),
      workers: workers(arguments),
      teardown: teardown(arguments),
      provisionWorkspace: arguments.values["workspace"] == .string("provisioned"),
      acknowledgeChangedBackend: acknowledgement(arguments),
      toolServersSpecified: arguments.values["tool_servers"] != nil,
      workspaceSpecified: arguments.values["workspace"] != nil,
      requireProvenInheritance: resume,
    )
    try request.validateTags()
    return request
  }

  private static func workspace(_ arguments: ReadArguments, required: Bool) throws -> String? {
    guard let value = arguments.values["workspace"]
    else {
      if required {
        throw ToolFailure(message: "workspace is required")
      }
      return nil
    }
    if value == .null || value == .string("provisioned") {
      return nil
    }
    guard let path = value.string, path.hasPrefix("/"), !path.contains("\u{0}") else {
      throw ToolFailure(
        message: "unsupportedWorkspace: supply an absolute path, provisioned or null",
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

  private static func tags(_ arguments: ReadArguments) throws -> [String] {
    guard let value = arguments.values["tags"] else { return [] }
    return try strings(value, name: "tags")
  }

  private static func strings(_ value: JSON, name: String) throws -> [String] {
    guard let entries = value.array else { throw ToolFailure(message: "\(name) must be an array") }
    return try entries.map {
      guard let string = $0.string
      else { throw ToolFailure(message: "\(name) must contain strings") }
      return string
    }
  }

  private static func workers(_ arguments: ReadArguments) throws -> Attachment? {
    guard let word = try arguments.string("workers") else { return nil }
    guard let value = Attachment(rawValue: word) else {
      throw ToolFailure(message: "workers must be attached or detached")
    }
    return value
  }

  private static func teardown(_ arguments: ReadArguments) throws -> TeardownPolicy? {
    guard let value = arguments.values["teardown"] else { return nil }
    guard let fields = value.object, Set(fields.keys).isSubset(of: ["command", "on"]),
          let command = fields["command"] else { throw ToolFailure(message: "invalid teardown") }
    let policy = try TeardownPolicy(
      command: strings(command, name: "command"),
      on: fields["on"].map { try strings($0, name: "on") },
    )
    // Resume can inherit a provisioned directory; the engine judges that from the record.
    if arguments.values["id"] == nil {
      try policy.validate(provisioned: arguments.values["workspace"] == .string("provisioned"))
    }
    return policy
  }

  private static func acknowledgement(_ arguments: ReadArguments) throws -> BackendTransition? {
    guard let value = arguments.values["acknowledge_changed_backend"] else { return nil }
    guard let fields = value.object,
          Set(fields.keys) == ["predecessor", "predecessor_fingerprint", "current_fingerprint"],
          let predecessor = fields["predecessor"]?.string.flatMap(DispatchID.init),
          let before = fields["predecessor_fingerprint"]?.string, !before.isEmpty,
          let current = fields["current_fingerprint"]?.string, !current.isEmpty
    else {
      throw ToolFailure(
        message: "acknowledge_changed_backend requires the exact predecessor and both fingerprints",
      )
    }
    return BackendTransition(
      predecessor: predecessor,
      predecessorFingerprint: before,
      currentFingerprint: current,
    )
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
