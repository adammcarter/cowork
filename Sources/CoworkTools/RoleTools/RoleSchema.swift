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
    schema["description"] = .string(ToolDescription.make(
      role.description + " Returns cowork-next/2 dispatch status including id, next-for and next.",
      properties: .object(properties),
      required: .array(required),
    ))
    return .object(schema)
  }
}
