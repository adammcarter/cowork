import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers

/// One running launch that says when it is signalled, so a test can see that
/// no worker was ever signalled before its ending was durable.
public struct MockJournalledHandle: LaunchHandle {
  private let handle: any LaunchHandle
  private let journal: DaemonJournal

  public init(handle: any LaunchHandle, journal: DaemonJournal) {
    self.handle = handle
    self.journal = journal
  }

  public var attachment: Attachment? {
    handle.attachment
  }

  public var id: DispatchID {
    handle.id
  }

  public func cancel() async {
    await journal.note("signal \(handle.id.value)")
    await handle.cancel()
  }

  public func sessionDetached() async {
    await journal.note("signal \(handle.id.value)")
    await handle.sessionDetached()
  }

  public func settled() async throws(SettlementFault) -> Ending {
    try await handle.settled()
  }
}
