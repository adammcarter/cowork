import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport

/// A daemon that answers a session listing and a per-dispatch conversation view
/// separately, so a test can stage one worker stopped on a question and another
/// that has merely spoken.
public actor MockWaitingWorkersDaemon: DaemonCalling {
  private var records: [Record] = []
  private var views: [String: ConversationView] = [:]
  private var listingFaults = false
  public private(set) var listings = 0
  public init() {}

  public func stage(_ record: Record, view: ConversationView? = nil) {
    records.append(record)
    if let view {
      views[record.id.value] = view
    }
  }

  /// The worker's conversation now reads `view`, as after its question was
  /// answered or its words were read.
  public func settle(_ id: DispatchID, view: ConversationView) {
    views[id.value] = view
  }

  /// The session listing fails from now on.
  public func failListings() {
    listingFaults = true
  }

  public func attach(_: SessionHello) -> Greeting {
    .serving(notes: [], resuming: [])
  }

  public func call(_ ask: SessionAsk) -> RegistryResult {
    switch ask {
    case .list:
      listings += 1
      guard !listingFaults else { return .failed(SessionFailure.unexpectedAnswer.said) }
      return .listed(token: "snapshot", records: records, nextOffset: nil, refusals: [])
    case let .conversationStatus(_, id):
      guard let view = views[id.value]
      else { return .failed(ConversationFailure.notConversation.said) }
      return .conversationStatus(view)
    case .backends:
      return .backends(BackendsListing(rows: []))
    default:
      return .failed(DaemonRefusal.requestMalformed("unexpected ask").said)
    }
  }

  public func close() {}
}

public extension ConversationView {
  /// A worker stopped on a question its caller has to answer.
  static func asking(_ text: String, number: Int = 1, unread: Int = 0) -> ConversationView {
    var journal = ConversationJournal()
    journal.turn = 1
    journal.phase = .awaiting
    journal.questions = [QuestionExchange(number: number, text: text)]
    return ConversationView(
      journal: journal,
      unreadMessages: unread,
      driverAvailable: true,
      transferFailed: false,
    )
  }

  /// A worker that has spoken and is still working.
  static func speaking(_ messages: [String], unread: Int) -> ConversationView {
    var journal = ConversationJournal()
    journal.turn = 1
    journal.phase = .running
    journal.messages = messages.map { ConversationMessage(text: $0) }
    return ConversationView(
      journal: journal,
      unreadMessages: unread,
      driverAvailable: true,
      transferFailed: false,
    )
  }
}
