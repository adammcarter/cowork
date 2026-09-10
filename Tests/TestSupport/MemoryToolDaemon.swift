import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport

public actor MemoryToolDaemon: DaemonCalling {
  public private(set) var hellos: [SessionHello] = []
  public private(set) var askNames: [String] = []
  public private(set) var milliseconds: [Int64] = []
  public private(set) var filters: [LedgerFilter] = []
  public private(set) var offsets: [Int?] = []
  public private(set) var closes = 0
  public private(set) var cancelled = 0
  public private(set) var recordedAsks: [SessionAsk] = []
  private var result: RegistryResult?
  private var waiting: Waited?
  public func setWaitResult(_ waited: Waited) {
    waiting = waited
  }

  private var holding = false
  public var waitCount: Int {
    milliseconds.count
  }

  public init() {}
  public func holdWaits() {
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
      return result ?? .status(ToolsRig.record)
    case let .wait(_, _, duration):
      askNames.append("wait")
      milliseconds.append(duration)
      if holding {
        do { try await Task.sleep(for: .seconds(600)) } catch { cancelled += 1
          throw error
        }
      }
      // A scripted wait answer wins over the scripted result, so a test can
      // stage the wait and the status it is followed by as two different facts.
      if let waiting {
        return .waited(waiting)
      }
      return result ?? .waited(.boundElapsed(after: .milliseconds(duration), waitsRunOut: 1))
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
      return result ?? .malformed("Unexpected mutation")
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
