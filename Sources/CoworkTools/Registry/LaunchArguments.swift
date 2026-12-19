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
    role: RoleProvenance? = nil,
  ) throws -> LaunchRequest {
    let task = try WriteArguments.text(arguments, "task")
    let intent = try WriteArguments.text(arguments, "intent", maximum: 120)
    let standing = try arguments.string("standing")
    if let standing {
      try Self.demandUsableStanding(standing)
    }
    var generator = SystemRandomNumberGenerator()
    let id = DispatchID(minting: &generator, at: UInt64(Date().timeIntervalSince1970 * 1000))
    let backend = try arguments.string("backend") ?? ""
    let parts = backend.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    let model = parts.count == 2 ? String(parts[1]) : try arguments.string("model")
    if model?.isEmpty == true {
      throw ToolFailure(.backendModelEmpty, "backend model must not be empty")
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
      role: role,
      approval: approval(arguments),
    )
    try request.validateTags()
    return request
  }

  /// Standing prose, judged before a launch request is even built.
  ///
  /// Two refusals, each with its own name, because a caller branches on them
  /// differently: prose that instructs nothing is a mistake to correct, and
  /// prose over the ceiling is a size to cut to. Partial delivery is forbidden,
  /// so what is over the bound is refused rather than trimmed — a truncated
  /// rule is worse than an absent one. Both come BEFORE any worker exists,
  /// because for a backend carrying its task in argv the spawn is itself the
  /// disclosure.
  static let standingCeiling = 65536
  static func demandUsableStanding(_ text: String) throws {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !text.contains("\u{0}")
    else { throw ToolFailure(
      .standingEmpty,
      "standing must be text that instructs something, without a NUL",
    ) }
    guard text.utf8.count <= standingCeiling else {
      throw ToolFailure(
        .standingTooLarge,
        "standing takes at most \(standingCeiling) UTF-8 bytes; this is \(text.utf8.count)",
      )
    }
  }

  /// The one posture a caller may state. Everything else a row declares for
  /// itself, so a dispatch asking for `auto` would be asking for nothing.
  private static func approval(_ arguments: ReadArguments) throws -> ApprovalPosture? {
    guard arguments.values["approval"] != nil else { return nil }
    let word = try WriteArguments.choice(arguments, "approval", allowed: [
      ApprovalPosture.bypass.rawValue,
    ])
    return ApprovalPosture(rawValue: word)
  }

  // @use-case:tools.start.a-workspace-is-a-path-or-a-word#launch-workspace-words
  private static func workspace(_ arguments: ReadArguments, required: Bool) throws -> String? {
    guard let value = arguments.values["workspace"]
    else {
      if required {
        throw ToolFailure(.workspaceRequired, "workspace is required")
      }
      return nil
    }
    // `none` and `provisioned` are words, never paths: a granted path is absolute.
    // A JSON null is how older callers say none; no schema offers it any more,
    // because a model reading "or null" beside a word writes the string "null".
    if value == .null || value == .string("none") || value == .string("provisioned") {
      return nil
    }
    guard let path = value.string, path.hasPrefix("/"), !path.contains("\u{0}") else {
      throw ToolFailure(
        .workspaceUnsupported,
        "workspace is an absolute path, or the word provisioned or none",
      )
    }
    return path
  }

  // @use-case:end tools.start.a-workspace-is-a-path-or-a-word#launch-workspace-words

  private static func interactive(_ arguments: ReadArguments) throws -> Bool {
    guard let value = arguments.values["interactive"] else { return false }
    guard case let .bool(flag) = value
    else { throw ToolFailure(.interactiveNotBoolean, "interactive must be boolean") }
    return flag
  }

  private static func tags(_ arguments: ReadArguments) throws -> [String] {
    guard let value = arguments.values["tags"] else { return [] }
    return try strings(value, name: "tags")
  }

  private static func strings(_ value: JSON, name: String) throws -> [String] {
    guard let entries = value.array else { throw ToolFailure(
      .argumentNotArray,
      "\(name) must be an array",
    ) }
    return try entries.map {
      guard let string = $0.string
      else { throw ToolFailure(.argumentNotStrings, "\(name) must contain strings") }
      return string
    }
  }

  private static func workers(_ arguments: ReadArguments) throws -> Attachment? {
    guard let word = try arguments.string("workers") else { return nil }
    guard let value = Attachment(rawValue: word) else {
      throw ToolFailure(.workersUnknown, "workers must be attached or detached")
    }
    return value
  }

  private static func teardown(_ arguments: ReadArguments) throws -> TeardownPolicy? {
    guard let value = arguments.values["teardown"] else { return nil }
    guard let fields = value.object, Set(fields.keys).isSubset(of: ["command", "on"]),
          let command = fields["command"]
    else { throw ToolFailure(
      .teardownInvalid,
      "invalid teardown",
    ) }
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
        .acknowledgementIncomplete,
        "acknowledge_changed_backend requires the exact predecessor and both fingerprints",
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
    else { throw ToolFailure(.toolServersNotArray, "tool_servers must be an array") }
    return try entries.map { entry in
      if let name = entry.string {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw ToolFailure(.toolServerNameEmpty, "empty tool server name") }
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
          .toolServerCommandRefused,
          "tool_servers entries name a declared server; command and args are refused",
        )
      }
      var environment: [String: String] = [:]
      if let supplied = fields["env"] {
        guard let values = supplied.object
        else { throw ToolFailure(.toolServerEnvNotObject, "server env must be an object") }
        for (key, value) in values {
          guard let text = value.string
          else { throw ToolFailure(.toolServerEnvNotStrings, "server env values must be strings") }
          environment[key] = text
        }
      }
      return ToolServerRequest(name: name, environment: environment)
    }
  }
}
