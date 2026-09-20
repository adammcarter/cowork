import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers

/// Supplies an answer without a ledger, socket or worker.
public struct MockScriptedRegistry: RegistryAnswering, ConversationServing {
  public let response: SessionAnswer?

  public init(_ response: SessionAnswer?) {
    self.response = response
  }

  public func close() async {}

  public func answer(_ ask: SessionAsk) async -> SessionAnswer? {
    response
  }
}

public extension MockScriptedRegistry {
  func perform(_ command: ConversationCommand, for id: DispatchID)
    async throws(ConversationFailure) -> ConversationJournal
  {
    if case let .conversation(journal)? = response?.result {
      return journal
    }
    if case let .conversationRefused(failure)? = response?.result {
      throw failure
    }
    throw .unknown
  }

  func view(
    _ id: DispatchID,
    caller: String,
  ) async throws(ConversationFailure) -> ConversationView {
    if case let .conversationStatus(view)? = response?.result {
      return view
    }
    throw .unknown
  }

  func attach(_ input: any ConversationInput, to id: DispatchID) async {}
  func detach(_ id: DispatchID) async {}
  func noticeQuestions(with observer: any QuestionNoticing) async {}
  func showedTheCaller(
    _ id: DispatchID,
    count: Int,
    caller: String,
  ) async throws(ConversationFailure) {}
  func question(for id: DispatchID) async -> Question? {
    guard case let .conversation(journal)? = response?.result, let pending = journal.pending
    else { return nil }
    return Question(number: pending.number, text: pending.text)
  }
}
