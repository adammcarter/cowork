import Darwin

// @use-case:registry.cross-process.a-failure-crosses-as-a-word-and-an-id#stderr
/// Failure lines written to this process's file descriptor 2: for the daemon,
/// the log file beside its socket.
///
/// Each line and its newline go out in one `write`, so lines written at once
/// from many connections never interleave. A write that fails is dropped: a
/// diagnostic never costs the answer it was written beside.
public struct StandardErrorFailures: FailureReporting {
  public init() {}

  public func report(_ failure: any FailureNaming) {
    let bytes = Array((FailureLine.of(failure) + "\n").utf8)
    var written = -1
    repeat {
      written = bytes.withUnsafeBytes { buffer in
        Darwin.write(STDERR_FILENO, buffer.baseAddress, buffer.count)
      }
    } while written < 0 && errno == EINTR
  }
}

// @use-case:end registry.cross-process.a-failure-crosses-as-a-word-and-an-id#stderr
