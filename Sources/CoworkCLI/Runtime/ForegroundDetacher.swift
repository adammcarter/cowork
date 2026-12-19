import CoworkDaemon
import CoworkTransport
import Foundation

/// A foreground server holds the same serving lease and pid note, but keeps its terminal session.
struct ForegroundDetacher: Detaching {
  func takeOwnSession() -> Int32 {
    ProcessInfo.processInfo.processIdentifier
  }

  func leaveStartingDirectory() -> String {
    FileManager.default.currentDirectoryPath
  }

  func recordServingProcess(at path: String) throws(DetachRefusal) -> Int32 {
    try Detacher().recordServingProcess(at: path)
  }

  func withdrawServingProcess(at path: String) {
    Detacher().withdrawServingProcess(at: path)
  }
}
