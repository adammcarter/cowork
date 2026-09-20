import CoworkDaemon
import CoworkTransport

/// `ProcessDescribing` for a process that is not this one.
///
/// Every field is deliberately unlike the running test's own, so a hello that
/// quietly took a value from the process reading it would be visible rather
/// than plausible.
public struct MockStatedProcess: ProcessDescribing {
  public let processID: Int32
  public let workingDirectory: String
  public let environment: [String: String]
  public let executablePath: String

  public init(
    processID: Int32 = 4242,
    workingDirectory: String = "/somewhere/else",
    environment: [String: String] = ["COWORK_SESSION": "s_stated"],
    executablePath: String = "/usr/local/bin/cowork",
  ) {
    self.processID = processID
    self.workingDirectory = workingDirectory
    self.environment = environment
    self.executablePath = executablePath
  }
}
