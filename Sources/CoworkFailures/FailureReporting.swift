/// Where a process writes what a failure knows.
///
/// The detail of a failure never leaves the process that caught it except
/// through here: the daemon's adopter writes to the daemon log, the session's
/// to the session's stderr.
public protocol FailureReporting: Sendable {
  func report(_ failure: any FailureNaming) async
}
