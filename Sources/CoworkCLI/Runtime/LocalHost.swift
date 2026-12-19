import CoworkDaemon
import CoworkTransport
import Foundation

/// The user's own machine: their home, this process, and the daemon behind
/// the socket. Built once, by the executable's `main`.
public struct LocalHost: BinaryHosting {
  public init() {}

  public var home: String {
    FileManager.default.homeDirectoryForCurrentUser.path
  }

  public var process: any ProcessDescribing {
    ThisProcess()
  }

  public var builds: any BuildNaming {
    ExecutableDigest()
  }

  public var clock: any Clock<Duration> {
    ContinuousClock()
  }

  public func connection() -> any BinaryConnecting {
    LocalConnection()
  }

  public func control() -> any DaemonControlling {
    LocalDaemonControl()
  }
}
