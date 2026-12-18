import CoworkCLI
import CoworkDaemon
import CoworkTransport

/// A host with nothing of the user's in it: a temporary home, a process that
/// states itself, and a daemon and its control the test scripts. A verb run on
/// it can reach nothing a test did not hand it.
public struct MockBinaryHost: BinaryHosting {
  /// Where `home` is: a directory of the test's own.
  public let root: TemporaryRoot
  public let process: any ProcessDescribing
  public let builds: any BuildNaming
  /// The dial a verb waits on between attempts.
  public let dial: ManualClock
  /// The way in every connection attempt is given.
  public let connecting: MockBinaryConnection
  /// What finds and stops the daemon.
  public let controlling: MockDaemonControl

  public init(
    environment: [String: String] = [:],
    connecting: MockBinaryConnection = MockBinaryConnection(),
    controlling: MockDaemonControl = MockDaemonControl(),
  ) throws {
    root = try TemporaryRoot()
    process = MockStatedProcess(
      workingDirectory: root.url.path,
      environment: environment,
    )
    builds = MockNamedBuilds()
    dial = ManualClock()
    self.connecting = connecting
    self.controlling = controlling
  }

  public var home: String {
    root.url.path
  }

  public var clock: any Clock<Duration> {
    dial
  }

  public func connection() -> any BinaryConnecting {
    connecting
  }

  public func control() -> any DaemonControlling {
    controlling
  }
}
