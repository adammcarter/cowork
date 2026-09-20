import CoworkConfig
import CoworkToolKit

enum RoleSchema {
  static func make(_ role: RoleTemplate) -> JSON {
    var schema = StartSchema.value.object ?? [:]
    var input = schema["inputSchema"]?.object ?? [:]
    var properties = input["properties"]?.object ?? [:]
    properties.removeValue(forKey: "task")
    var required: [JSON] = ["backend", "workspace", "intent"]
    for slot in role.slots {
      properties[slot.name] = ["type": "string", "description": .string(slot.description)]
      if slot.required {
        required.append(.string(slot.name))
      }
    }
    input["properties"] = .object(properties)
    input["required"] = .array(required)
    schema["inputSchema"] = .object(input)
    schema["name"] = .string(role.toolName)
    // A role IS a dispatch, and it borrows `dispatch_start`'s whole schema —
    // but not its picture. It is its own set in a client's list, and the family
    // the drawing came with has to be replaced rather than inherited.
    schema["icons"] = [ToolFamily.role.icon.entry]
    // The title comes with the same inheritance and is just as wrong: every
    // role would read as "Send work to a worker" in a client's list, and they
    // would all collide with each other. A role already carries the words
    // whoever wrote the template chose for it.
    var annotations = schema["annotations"]?.object ?? [:]
    annotations["title"] = .string(role.description)
    schema["annotations"] = .object(annotations)
    schema["description"] = .string(ToolDescription.make(
      role.description + provenance(role)
        + " Returns cowork-next/2 dispatch status including id, next-for and next.",
      properties: .object(properties),
      required: .array(required),
    ))
    return .object(schema)
  }

  /// Where the template came from and which bytes it is, so a reader can tell
  /// a role their user installed from one that arrived with a repository.
  /// Silent when the template came from no file: an absence, never a guess.
  private static func provenance(_ role: RoleTemplate) -> String {
    guard let origin = role.origin, let digest = role.digest else { return "" }
    return " Template read from " + origin + " (" + digest + ")."
  }
}
