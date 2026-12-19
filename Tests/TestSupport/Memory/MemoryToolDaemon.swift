import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport

public actor MemoryToolDaemon: DaemonCalling, Changing {
  public nonisolated let changes = Tally()
  public private(set) var hellos: [SessionHello] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var askNames: [String] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var filters: [LedgerFilter] = []
  public private(set) var offsets: [Int?] = []
  public private(set) var closes = 0 {
    didSet { changes.add("changed") }
  }

  public private(set) var cancelled = 0 {
    didSet { changes.add("changed") }
  }

  public private(set) var recordedAsks: [SessionAsk] = [] {
    didSet { changes.add("changed") }
  }

  /// How many status asks arrived, held ones included.
  public private(set) var statusCount = 0 {
    didSet { changes.add("changed") }
  }

  private var result: RegistryResult?
  private var holding = false

  public init() {}

  /// Parks every status ask until it is cancelled, so a test has a call that
  /// stays in flight for as long as it needs one.
  public func holdStatus() {
    holding = true
  }

  public func setResult(_ result: RegistryResult) {
    self.result = result
  }

  public func attach(_ hello: SessionHello) -> Greeting {
    hellos.append(hello)
    return .serving(notes: [], resuming: [])
  }

  public func call(_ ask: SessionAsk) async throws -> RegistryResult {
    recordedAsks.append(ask)
    switch ask {
    case .status:
      askNames.append("status")
      statusCount += 1
      if holding {
        await Tally.untilCancelled()
        cancelled += 1
        throw CancellationError()
      }
      return result ?? .status(ToolsRig.record)
    case let .list(_, filter, _, offset, _):
      askNames.append("list")
      filters.append(filter)
      offsets.append(offset)
      return result ?? .listed(token: "snapshot", records: [], nextOffset: nil, refusals: [])
    case let .tags(_, filter):
      askNames.append("tags")
      filters.append(filter)
      return result ?? .tags([], refusals: [])
    case .conversationStatus:
      return conversationResult()
    default:
      askNames.append("unexpected mutation")
      return result ?? .failed(DaemonRefusal.requestMalformed("Unexpected mutation").said)
    }
  }

  private func conversationResult() -> RegistryResult {
    if let result, case let .conversation(journal) = result {
      return .conversationStatus(ConversationView(
        journal: journal,
        unreadMessages: 0,
        driverAvailable: false,
        transferFailed: false,
      ))
    }
    askNames.append("conversationStatus")
    var journal = ConversationJournal()
    journal.turn = 3
    journal.phase = .awaiting
    journal.messages = [ConversationMessage(text: "message")]
    journal.questions = [QuestionExchange(number: 1, text: "Which option?")]
    return .conversationStatus(ConversationView(
      journal: journal,
      unreadMessages: 1,
      driverAvailable: true,
      transferFailed: false,
    ))
  }

  public func close() {
    closes += 1
  }
}
