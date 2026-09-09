/// Which role composed a dispatch, and where that template came from.
///
/// Recorded rather than only rendered, because "which template produced this
/// task" is a question asked of a dispatch long after the reply that started it
/// has gone. Origin and digest are optional and absent rather than invented: a
/// template parsed from text that came from no file has neither, and giving it
/// one would be a claim cowork has not established.
public struct RoleProvenance: Sendable, Codable, Equatable {
  public let name: String
  public let origin: String?
  public let digest: String?
  public init(name: String, origin: String? = nil, digest: String? = nil) {
    self.name = name
    self.origin = origin
    self.digest = digest
  }
}
