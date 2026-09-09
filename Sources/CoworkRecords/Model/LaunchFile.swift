/// The cleanup manifest is durable before either the temporary or final file
/// is materialized. A unique ownership tag and the parent identity distinguish
/// this launch's files from a replacement at the same path.
public struct LaunchFile: Equatable, Codable, Sendable {
  public let path: String
  public let token: String
  public let directoryDevice: Int32
  public let directoryInode: UInt64
  /// What the file was written for. Absent on records written before roles
  /// were recorded, which is unproven rather than ordinary.
  public let role: LaunchFileRole?

  public init(
    path: String,
    token: String,
    directoryDevice: Int32,
    directoryInode: UInt64,
    role: LaunchFileRole? = nil,
  ) {
    self.path = path
    self.token = token
    self.directoryDevice = directoryDevice
    self.directoryInode = directoryInode
    self.role = role
  }
}
