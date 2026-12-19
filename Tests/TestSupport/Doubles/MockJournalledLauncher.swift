import CoworkContract
import CoworkWorkers

/// One launcher whose handles say when they are signalled.
public struct MockJournalledLauncher: Launching {
  private let launching: any Launching
  private let journal: DaemonJournal

  public init(launching: any Launching, journal: DaemonJournal) {
    self.launching = launching
    self.journal = journal
  }

  public func launch(
    _ request: LaunchRequest, as row: String,
  ) async throws(LaunchRefusal) -> any LaunchHandle {
    try await MockJournalledHandle(handle: launching.launch(request, as: row), journal: journal)
  }
}
