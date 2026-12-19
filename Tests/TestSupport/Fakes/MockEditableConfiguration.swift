import CoworkConfig
import CoworkDaemon

/// `ConfigurationReading` over a file a test edits by hand: its bytes, its
/// stamp and whether it loads, with every digest and read counted, so a test
/// can prove what a look cost as well as what it said.
public actor MockEditableConfiguration: ConfigurationReading {
  public private(set) var digests = 0
  public private(set) var reads = 0
  private var bytes: String?
  private var loads: Bool
  private var stamped: FileStamp?
  private var edits: Int64 = 0

  /// `stamping` false is a reader that cannot say anything cheaply, so every
  /// look digests.
  public init(bytes: String = "one", loads: Bool = true, stamping: Bool = true) {
    self.bytes = bytes
    self.loads = loads
    stamped = stamping ? Self.stamp(0, size: bytes.utf8.count) : nil
  }

  /// The file is rewritten: its stamp moves whatever the bytes are.
  public func edit(to bytes: String, loads: Bool = true) {
    self.bytes = bytes
    self.loads = loads
    edits += 1
    if stamped != nil {
      stamped = Self.stamp(edits, size: bytes.utf8.count)
    }
  }

  /// Suspends before it answers, as a real read does, so looks asked
  /// together really do overlap.
  public func digest() async -> String? {
    digests += 1
    let bytes = bytes
    await Task.yield()
    return bytes.map { "digest-of-" + $0 }
  }

  public func stamp() -> FileStamp? {
    stamped
  }

  public func read() async throws(ConfigurationFault) -> any ConfigurationDescribing {
    reads += 1
    let loads = loads
    await Task.yield()
    guard loads else {
      throw ConfigurationFault(path: "/config.toml", reason: "will not load")
    }
    return MockScriptedConfiguration.oneRow()
  }

  private static func stamp(_ edit: Int64, size: Int) -> FileStamp {
    FileStamp(
      device: 1,
      inode: 7,
      size: Int64(size),
      modified: .seconds(edit),
      changed: .seconds(edit),
    )
  }
}
