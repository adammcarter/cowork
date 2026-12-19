/// Argument names come from the closed schema, so documentation cannot invent aliases.
package enum ToolDescription {
  package static func make(_ purpose: String, properties: JSON, required: JSON) -> String {
    let mandatory = Set((required.array ?? []).compactMap(\.string))
    let arguments = (properties.object ?? [:]).keys.sorted().map { key in
      let property = properties[key]
      let choices = property["enum"].array?.compactMap(\.string).joined(separator: " | ")
      let details = property["description"].string ?? ""
      return "`" + key + "` (" + (mandatory.contains(key) ? "required" : "optional") + ")"
        + (choices.map { ": " + $0 } ?? "") + (details.isEmpty ? "" : ": " + details)
    }
    return purpose + " Arguments: " +
      (arguments.isEmpty ? "none" : arguments.joined(separator: "; ")) + "."
  }
}
