import CoworkTransport

/// Today's configuration file will not load, and this says which file and what
/// is wrong with it. One value rather than an enum: whether the file was
/// unreadable, unparseable or merely refused is Config's distinction to draw,
/// and by the time a session is being told, all three read the same way.
public struct ConfigurationFault: Error, Equatable, CustomStringConvertible {
  public let path: String
  public let reason: String

  public init(path: String, reason: String) {
    self.path = path
    self.reason = reason
  }

  public var description: String {
    "\(path): \(reason)"
  }
}
