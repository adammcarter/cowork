import CoworkConfig
import CoworkRecords
import CoworkToolKit

struct RoleHandler: ToolHandling {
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
      return try await StartAnswer.call(
        ReadArguments(.object(values), schema: StartSchema.value),
        context: context,
        role: RoleProvenance(name: role.toolName, origin: role.origin, digest: role.digest),
      )
    }
  }
}

public func roleTools(
  _ roles: [RoleTemplate],
  daemon: any DaemonCalling,
  session: String,
) -> [any ToolHandling] {
  let context = WriteContext(daemon: daemon, session: session)
  return roles.map { RoleHandler(role: $0, context: context) }
}
