import Darwin

/// The daemon's log as it really is: its stderr, which a detached daemon has
/// pointed at the log beside its socket.
public struct StandardErrorLog: DaemonLogWriting {
  public init() {}

  public func write(line: String) {
    let bytes = Array((line + "\n").utf8)
    var written = -1
    repeat {
      written = bytes.withUnsafeBytes { buffer in
        Darwin.write(STDERR_FILENO, buffer.baseAddress, buffer.count)
      }
    } while written < 0 && errno == EINTR
  }
}
