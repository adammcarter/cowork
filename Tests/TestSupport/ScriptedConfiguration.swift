import CoworkConfig
import CoworkDaemon
import CoworkTransport

/// `ConfigurationReading` from a script: what the file says, read by read.
///
/// The daemon reads once per attaching session, so a script of one answer per
/// read is exactly the shape of the thing being proved — an edit between two
/// sessions, or a file that stops loading halfway through the afternoon.
public actor ScriptedConfiguration: ConfigurationReading {
  /// What the file says on one read.
  public enum Says: Sendable {
    case loads(any ConfigurationDescribing)
    case willNotLoad(String)
  }

  public private(set) var reads = 0

  private let path: String
  private var script: [Says]
  private let afterwards: Says
  private let journal: DaemonJournal?

  /// Answers the script in order, then `afterwards` for every read after.
  public init(
    at path: String = "/config.toml",
    _ script: [Says] = [],
    afterwards: Says = .loads(ScriptedConfiguration.oneRow()),
    journal: DaemonJournal? = nil,
  ) {
    self.path = path
    self.script = script
    self.afterwards = afterwards
    self.journal = journal
  }

  public func read() async throws(ConfigurationFault) -> any ConfigurationDescribing {
    reads += 1
    await journal?.note("configuration")
    let says = script.isEmpty ? afterwards : script.removeFirst()
    switch says {
    case let .loads(configuration):
      return configuration
    case let .willNotLoad(reason):
      throw ConfigurationFault(path: path, reason: reason)
    }
  }

  /// A configuration with one CLI row under `c`, which is all a daemon test
  /// needs to launch something.
  public static func oneRow(
    _ row: CLI = LaunchStage.minimalRow(),
    named name: String = "c",
    providers: [String: any ProviderDescribing] = [:],
  ) -> any ConfigurationDescribing {
    Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: providers,
      clis: [name: row],
    )
  }
}
