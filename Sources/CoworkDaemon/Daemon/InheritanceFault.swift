import CoworkFailures

// @use-case:binary.daemon.safe-status-and-stop#inheritance-fault-word
/// The work a daemon found on disk could not be taken in, so it will not serve.
public struct InheritanceFault: Error, Equatable, FailureNaming {
  /// What went wrong, in the system's words: the daemon's log only.
  public let reason: String

  public init(_ error: any Error) {
    reason = "\(error)"
  }

  public var word: FailureWord {
    .fault("daemon.inherit_failed")
  }

  public var detail: String? {
    reason
  }
}

// @use-case:end binary.daemon.safe-status-and-stop#inheritance-fault-word
