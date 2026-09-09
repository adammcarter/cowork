public enum RoleFailure: String, Error, Sendable {
  case notOwned = "role.not-owned"
  case malformed = "role.malformed"
  case invalidSlot = "role.invalid_slot"
  case invalidTemplate = "role.invalid_template"
  case unreadable = "role.unreadable"
}
