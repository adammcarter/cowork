import Foundation

/// Everything needed to start one process. The launcher assembles this from an
/// invocation, an environment and shaped stdin; nothing here knows about rows.
public struct ProcessSpec: Equatable, Sendable {
  public let executable: String
  public let arguments: [String]
  public let environment: [String: String]
  public let workingDirectory: String?
  public let stdin: Data?

  public init(
    executable: String,
    arguments: [String],
    environment: [String: String],
    workingDirectory: String? = nil,
    stdin: Data? = nil,
  ) {
    self.executable = executable
    self.arguments = arguments
    self.environment = environment
    self.workingDirectory = workingDirectory
    self.stdin = stdin
  }
}
