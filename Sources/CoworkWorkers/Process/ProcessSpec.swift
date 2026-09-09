import CoworkRecords
import Foundation

/// Everything needed to start one process. The launcher assembles this from an
/// invocation, an environment and shaped stdin; nothing here knows about rows.
public struct ProcessSpec: Equatable, Sendable {
  public var kernelStreams: KernelStreams?
  public let executable: String
  public let arguments: [String]
  public let environment: [String: String]
  public let workingDirectory: String?
  public let keepInputOpen: Bool
  public let stdin: Data?

  public init(
    executable: String,
    arguments: [String],
    environment: [String: String],
    workingDirectory: String? = nil,
    stdin: Data? = nil,
    keepInputOpen: Bool = false,
  ) {
    self.executable = executable
    self.arguments = arguments
    self.environment = environment
    self.workingDirectory = workingDirectory
    self.stdin = stdin
    self.keepInputOpen = keepInputOpen
  }
}
