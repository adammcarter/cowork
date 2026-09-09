/// Who started a dispatch: the host session, as observed at the time.
public struct Origin: Equatable, Sendable, Codable {
  /// The lineage root every dispatch a session starts shares.
  public let session: String
  /// The host program, as its own environment names it.
  public let host: String?

  public init(session: String, host: String? = nil) {
    self.session = session
    self.host = host
  }
}
