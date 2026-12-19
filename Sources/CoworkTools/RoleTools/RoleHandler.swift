import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkToolKit

struct RoleHandler: TaskAdmitting {
  let role: RoleTemplate
  let context: WriteContext
  var name: String {
    role.toolName
  }

  var schema: JSON {
    RoleSchema.make(role)
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await StartAnswer.call(
        start(arguments),
        context: context,
        role: provenance,
      )
    }
  }

  // @use-case:tools.sdk-session.a-launch-runs-as-a-task#role
  /// A role's launch runs as a task exactly as `dispatch_start`'s does, with
  /// the same task, standing and provenance its plain call sends.
  func admit(arguments: JSON) async -> TaskAdmission {
    await context.admit(arguments, schema: schema, watching: .launch) { arguments in
      let launched = try await StartAnswer.launch(
        start(arguments),
        context: context,
        role: provenance,
      )
      return Admitted(answer: launched.answer, watched: launched.started)
    }
  }

  // @use-case:end tools.sdk-session.a-launch-runs-as-a-task#role

  private var provenance: RoleProvenance {
    RoleProvenance(name: role.toolName, origin: role.origin, digest: role.digest)
  }

  /// The role's arguments as `dispatch_start` reads them: its slots rendered
  /// into the task, and its own standing ahead of the caller's.
  private func start(_ arguments: ReadArguments) throws -> ReadArguments {
    var values = arguments.values
    var slots: [String: String] = [:]
    for slot in role.slots {
      if let value = try arguments.string(slot.name) {
        slots[slot.name] = value
      }
      values.removeValue(forKey: slot.name)
    }
    values["task"] = try .string(role.render(role.template, values: slots))
    if let standing = role.standing {
      let own = try role.render(standing, values: slots)
      let caller = try arguments.string("standing")
      values["standing"] = .string(own + (caller.map { "\n\n" + $0 } ?? ""))
    }
    return try ReadArguments(.object(values), schema: StartSchema.value)
  }
}

/// `clock` paces each role launch's watch: production passes none and keeps
/// the real one.
public func roleTools(
  _ roles: [RoleTemplate],
  daemon: any DaemonCalling,
  session: String,
  clock: any Clock<Duration> = ContinuousClock(),
  failures: any FailureReporting = SessionFailureLines(),
) -> [any ToolHandling] {
  let context = WriteContext(daemon: daemon, session: session, clock: clock, failures: failures)
  return roles.map { RoleHandler(role: $0, context: context) }
}
