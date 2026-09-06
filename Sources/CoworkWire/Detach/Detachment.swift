/// What detaching actually did, in the terms anything can check afterwards.
public struct Detachment: Equatable, Sendable {
  /// The session the daemon is in now, which is its own.
  public let session: Int32
  /// Where it is now, which is not where it was started.
  public let workingDirectory: String
  /// The process now serving, as written down.
  public let servingProcess: Int32

  public init(session: Int32, workingDirectory: String, servingProcess: Int32) {
    self.session = session
    self.workingDirectory = workingDirectory
    self.servingProcess = servingProcess
  }
}
