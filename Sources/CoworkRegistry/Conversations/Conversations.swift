import CoworkContract
import CoworkRecords
import CoworkWorkers

actor Conversations: ConversationServing, TurnNoticing {
  private let records: any RecordStoring
  private var inputs: [DispatchID: any ConversationInput] = [:]
  private var transfers: [DispatchID: Task<Void, Never>] = [:]
  private var failed: Set<DispatchID> = []
  private var seen: [String: [DispatchID: Int]] = [:]
  private var observer: (any QuestionNoticing)?

  init(records: any RecordStoring) {
    self.records = records
  }

  func attach(_ input: any ConversationInput, to id: DispatchID) async {
    guard inputs[id] == nil else { return }
    inputs[id] = input
    await (input as? any TurnObserving)?.noticeTurns(with: self)
  }

  func awaitingInput(_ id: DispatchID, turn: Int) async {
    await observer?.awaitingInput(id, turn: turn)
  }

  func detach(_ id: DispatchID) async {
    let transfer = transfers.removeValue(forKey: id)
    transfer?.cancel()
    let input = inputs.removeValue(forKey: id)
    await input?.closeInput()
    await transfer?.value
  }

  func noticeQuestions(with observer: any QuestionNoticing) {
    self.observer = observer
  }

  func perform(_ command: ConversationCommand, for id: DispatchID)
    async throws(ConversationFailure) -> ConversationJournal
  {
    try command.validate()
    let record = try await read(id)
    if let ending = record.ending {
      throw .ended(ending.state)
    }
    let input = try driver(command, for: id, record: record)
    let journal = try await records.converse(id, command)
    switch command {
    case .ask:
      if let pending = journal.pending {
        await observer?.asked(id, Question(number: pending.number, text: pending.text))
      }
    case let .reply(_, text):
      if let input {
        transfers[id] = Task {
          do { try await input.send(ConversationFrame(turn: journal.turn, message: text)) } catch {
            failed.insert(id)
            _ = try? await records.converse(id, .inputFailed)
          }
        }
      }
    case .awaitTurn:
      await observer?.awaitingInput(id, turn: journal.turn)
    case .finish:
      await input?.closeInput()
    default: break
    }
    return journal
  }

  private func driver(_ command: ConversationCommand, for id: DispatchID, record: Record)
    throws(ConversationFailure) -> (any ConversationInput)?
  {
    switch command {
    case .reply, .finish:
      guard let journal = record.conversation,
            journal.phase != .idle else { throw .notConversation }
      guard let held = inputs[id] else { throw .driverLost }
      guard !failed.contains(id),
            record.conversation?.inputFailed != true else { throw .transferFailed }
      return held
    default: return nil
    }
  }

  func view(
    _ id: DispatchID,
    caller: String,
  ) async throws(ConversationFailure) -> ConversationView {
    let record = try await read(id)
    let journal = record.conversation ?? ConversationJournal()
    return ConversationView(
      journal: journal,
      unreadMessages: max(0, journal.messages.count - (seen[caller]?[id] ?? 0)),
      driverAvailable: record.ending == nil && inputs[id] != nil,
      transferFailed: failed.contains(id) || journal.inputFailed,
    )
  }

  func showedTheCaller(
    _ id: DispatchID,
    count: Int,
    caller: String,
  ) async throws(ConversationFailure) {
    let record = try await read(id)
    guard count >= 0,
          count <= (record.conversation?.messages.count ?? 0) else { throw .invalidInput }
    seen[caller, default: [:]][id] = max(seen[caller]?[id] ?? 0, count)
  }

  func question(for id: DispatchID) async -> Question? {
    guard let record = try? await read(id), record.ending == nil,
          let pending = record.conversation?.pending else { return nil }
    return Question(number: pending.number, text: pending.text)
  }

  private func read(_ id: DispatchID) async throws(ConversationFailure) -> Record {
    do {
      guard let record = try await records.read(id) else { throw ConversationFailure.unknown }
      return record
    } catch let failure as ConversationFailure { throw failure
    } catch let failure as RecordStoreFailure { throw .storage(failure) } catch {
      throw .storage(.unreadable(
        id,
        "conversation read failed",
      ))
    }
  }
}
