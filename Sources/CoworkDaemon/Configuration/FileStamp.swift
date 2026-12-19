/// What the filesystem says about a file without reading it: which file it
/// is, how long, and when it last changed. Cheap to take, so it is taken on
/// every look, and the bytes are digested only when it moves.
public struct FileStamp: Equatable, Sendable {
  public let device: Int64
  public let inode: UInt64
  public let size: Int64
  public let modified: Duration
  public let changed: Duration

  public init(
    device: Int64,
    inode: UInt64,
    size: Int64,
    modified: Duration,
    changed: Duration,
  ) {
    self.device = device
    self.inode = inode
    self.size = size
    self.modified = modified
    self.changed = changed
  }
}
