import CoworkFailures

/// What a task came to, once it came to something.
public enum TaskResult: Equatable, Sendable, Codable {
  /// The dispatch ended and its settlement was discharged.
  case ended(Ending)
  /// The worker stopped to ask its caller something after the watch began.
  case askedItsCaller(number: Int, text: String)
  /// A conversation finished a turn after the watch began and is waiting.
  case awaitingInput(turn: Int)
  /// The dispatch the note names is not on record.
  case noSuchDispatch(DispatchID)
  /// The dispatch ended but its settlement failed and is still failing.
  case settlementFault(SaidFailure)
  /// The dispatch's record could not be read.
  case recordUnreadable(SaidFailure)

  /// A note written before these were words held their text: it still reads,
  /// as the word that case says.
  public init(from decoder: any Decoder) throws {
    self = switch try StoredTaskResult(from: decoder) {
    case let .ended(ending): .ended(ending)
    case let .askedItsCaller(number, text): .askedItsCaller(number: number, text: text)
    case let .awaitingInput(turn): .awaitingInput(turn: turn)
    case let .noSuchDispatch(id): .noSuchDispatch(id)
    case let .settlementFault(stored): .settlementFault(stored.said ?? Self.faulted)
    case let .recordUnreadable(stored): .recordUnreadable(stored.said ?? Self.unreadable)
    }
  }

  private static let faulted = SaidFailure(word: .fault("settlement.faulted"), id: nil)
  private static let unreadable = SaidFailure(word: .fault("unreadable"), id: nil)
}
