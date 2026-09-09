enum RoleRendering {
  static func render(
    _ text: String,
    values: [String: String],
    names: Set<String>,
  ) throws -> String {
    var result = ""
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      let next = text.index(after: index)
      if character == "{" {
        if next < text.endIndex, text[next] == "{" {
          result.append("{")
          index = text.index(after: next)
          continue
        }
        guard let end = text[next...].firstIndex(of: "}") else { throw RoleFailure.invalidTemplate }
        let key = String(text[next ..< end])
        guard names.contains(key) else { throw RoleFailure.invalidTemplate }
        result += values[key] ?? ""
        index = text.index(after: end)
      } else if character == "}" {
        guard next < text.endIndex, text[next] == "}" else { throw RoleFailure.invalidTemplate }
        result.append("}")
        index = text.index(after: next)
      } else {
        result.append(character)
        index = next
      }
      guard result.utf8.count <= 65536 else { throw RoleFailure.invalidTemplate }
    }
    return result
  }
}
