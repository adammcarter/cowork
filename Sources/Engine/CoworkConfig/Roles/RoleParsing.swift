import Foundation

enum RoleParsing {
  static func parse(_ text: String, project: Bool) throws -> RoleTemplate {
    guard text.utf8.count <= 81920 else { throw RoleFailure.malformed }
    var lines = text.components(separatedBy: "\n")
    let wrapped = lines.first == "+++"
    if wrapped {
      lines.removeFirst()
    }
    guard let separator = lines.firstIndex(of: wrapped ? "+++" : "---")
    else { throw RoleFailure.malformed }
    let document: [String: ConfigValue]
    do { document = try TOMLDocumentReader().read(lines[..<separator].joined(separator: "\n"))
    } catch { throw RoleFailure.malformed }
    guard Set(document.keys).isSubset(of: ["name", "description", "slot", "standing"]),
          let name = document["name"]?.string, validName(name),
          !name.hasPrefix("role_"), !name.hasPrefix("project_role_"),
          let description = document["description"]?.string, !description.isEmpty,
          description.utf8.count <= 2048 else { throw RoleFailure.malformed }
    var slots = try parseSlots(document["slot"])
    if wrapped,
       slots.isEmpty
    {
      slots = [RoleSlot(name: "task", description: "Task", required: true)]
    }
    let template = lines[(separator + 1)...].joined(separator: "\n")
    guard !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw RoleFailure.invalidTemplate }
    let names = Set(slots.map(\.name))
    _ = try RoleRendering.render(template, values: [:], names: names)
    let standing = document["standing"]?.string
    if document["standing"] != nil {
      guard let standing, !standing.isEmpty else { throw RoleFailure.invalidTemplate }
      _ = try RoleRendering.render(standing, values: [:], names: names)
    }
    return RoleTemplate(
      toolName: (project ? "project_role_" : "role_") + name,
      description: description,
      slots: slots,
      template: template,
      standing: standing,
    )
  }

  private static func validName(_ name: String) -> Bool {
    !name.isEmpty && name.utf8.count <= 48 && name.utf8
      .allSatisfy { (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 95 }
  }

  private static func parseSlots(_ value: ConfigValue?) throws -> [RoleSlot] {
    guard let value else { return [] }
    guard let entries = value.array else { throw RoleFailure.invalidSlot }
    var names: Set<String> = []
    let reserved: Set = [
      "backend",
      "workspace",
      "intent",
      "effort",
      "tool_servers",
      "interactive",
      "workers",
      "tags",
      "standing",
      "teardown",
    ]
    return try entries.map { entry in
      guard let row = entry.table, Set(row.keys).isSubset(of: ["name", "description", "required"]),
            let name = row["name"]?.string, validName(name), !reserved.contains(name),
            names.insert(name).inserted,
            let description = row["description"]?.string, !description.isEmpty,
            row["required"] == nil || row["required"]?.isBoolean == true
      else { throw RoleFailure.invalidSlot }
      return RoleSlot(
        name: name,
        description: description,
        required: row["required"] != .boolean(false),
      )
    }
  }
}
