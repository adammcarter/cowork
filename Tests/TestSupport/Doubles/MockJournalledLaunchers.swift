import CoworkConfig
import CoworkDaemon
import CoworkTransport
import CoworkWorkers

/// `LauncherMaking` whose launchers note every signal a worker is sent, and
/// every configuration and set of credentials they were made with.
///
/// The configurations matter because "read afresh for every session" is only
/// provable if you can see WHICH configuration a session's launcher was built
/// from; the signals matter because "durable before signalled" is a rule about
/// order.
public actor MockJournalledLaunchers: LauncherMaking {
  /// What each launcher was made with, in the order they were made.
  public private(set) var made: [(any ConfigurationDescribing, any Credentials)] = []

  private let making: any LauncherMaking
  private let journal: DaemonJournal

  public init(making: any LauncherMaking, journal: DaemonJournal) {
    self.making = making
    self.journal = journal
  }

  public func launcher(
    for configuration: any ConfigurationDescribing, credentials: any Credentials,
  ) async -> any Launching {
    made.append((configuration, credentials))
    return await MockJournalledLauncher(
      launching: making.launcher(for: configuration, credentials: credentials),
      journal: journal,
    )
  }
}
