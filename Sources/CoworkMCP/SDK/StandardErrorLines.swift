import Darwin

/// Diagnostic lines written to file descriptor 2, each followed by a newline.
///
/// A write that fails (stderr closed, a reader gone) is dropped: a diagnostic
/// never costs the session. The runtime makes the descriptor raise no SIGPIPE.
public struct StandardErrorLines: DiagnosticWriting {
  /// Writes to this process's stderr.
  public init() {}

  /// Writes `line` and a newline to file descriptor 2, whole or not at all
  /// past the first failed write.
  public func write(_ line: String) async {
    var bytes = Array((line + "\n").utf8)
    var offset = 0
    while offset < bytes.count {
      let written = bytes.withUnsafeMutableBytes { buffer in
        Darwin.write(STDERR_FILENO, buffer.baseAddress?.advanced(by: offset), buffer.count - offset)
      }
      if written > 0 {
        offset += written
      } else if written < 0, errno == EINTR {
        continue
      } else {
        return
      }
    }
  }
}
