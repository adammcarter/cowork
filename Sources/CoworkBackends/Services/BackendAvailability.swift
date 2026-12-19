import CoworkConfig
import Foundation

public struct BackendAvailability: Sendable {
  public let available: Bool
  public let evidence: String
}

public func backendAvailability(_ row: any CLIDescribing) -> BackendAvailability {
  let executable = (row.executable as NSString).expandingTildeInPath
  let available: Bool = if executable.contains("/") {
    FileManager.default.isExecutableFile(atPath: executable)
  } else {
    ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].contains {
      FileManager.default.isExecutableFile(atPath: $0 + "/" + executable)
    }
  }
  return BackendAvailability(
    available: available,
    evidence: available ? "executable_found" : "executable_missing",
  )
}
