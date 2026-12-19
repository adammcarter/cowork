import CoworkFailures
import CoworkMCP

/// A session's failures, each written as one escaped line through the
/// session's own line writer: stderr, which the harness keeps as the server's
/// log. Never through the session's diagnostics, which carry no free text.
public struct SessionFailureLines: FailureReporting {
  private let lines: any DiagnosticWriting

  /// Writes through `lines`, the process's stderr unless a test keeps them.
  public init(lines: any DiagnosticWriting = StandardErrorLines()) {
    self.lines = lines
  }

  /// Writes `failure` as one escaped line.
  public func report(_ failure: any FailureNaming) async {
    await lines.write(FailureLine.of(failure))
  }
}
