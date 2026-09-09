/// Whether a resolved attachment came from a request/row or the general default.
public enum AttachmentProvenance: String, Sendable, Codable {
  case explicit
  case resolvedDefault
}
