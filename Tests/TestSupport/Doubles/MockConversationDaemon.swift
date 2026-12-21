import CoworkContract
import CoworkFailures
import CoworkTransport

/// A daemon that holds one dispatch's record and conversation in memory and
/// hands them back as they are, so a test can stand a conversation of any
/// size behind a parent's read without a worker, a socket or a record file.
public actor MockConversationDaemon: DaemonCalling {
  private var record: Record
  private var journal: ConversationJournal
  private let unreadMessages: Int

  public init(
    record: Record = ToolsRig.record,
    journal: ConversationJournal,
    unreadMessages: Int = 0,
  ) {
    self.record = record
    self.journal = journal
    self.unreadMessages = unreadMessages
  }

  /// The worker said one more thing, as the journal appends it.
  public func append(_ message: ConversationMessage) {
    journal.messages.append(message)
  }

  public func attach(_: SessionHello) -> Greeting {
    .serving(notes: [], resuming: [])
  }

  public func call(_ ask: SessionAsk) async throws -> RegistryResult {
    switch ask {
    case .conversationStatus, .showed: view
    case .status: .status(record)
    case .configurationStanding: .configurationStanding(.current)
    default: .failed(DaemonRefusal.requestMalformed("Unexpected ask").said)
    }
  }

  private var view: RegistryResult {
    .conversationStatus(ConversationView(
      journal: journal,
      unreadMessages: unreadMessages,
      driverAvailable: record.ending == nil,
      transferFailed: false,
    ))
  }

  public func close() {}
}
