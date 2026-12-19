import CoworkContract
import CoworkRecords
import CoworkWorkers

public protocol ConversationServing: QuestionWatching {
  func perform(_ command: ConversationCommand, for id: DispatchID) async throws(ConversationFailure)
    -> ConversationJournal
  func view(_ id: DispatchID, caller: String) async throws(ConversationFailure) -> ConversationView
  func attach(_ input: any ConversationInput, to id: DispatchID) async
  func detach(_ id: DispatchID) async
  func noticeQuestions(with observer: any QuestionNoticing) async
  func showedTheCaller(
    _ id: DispatchID,
    count: Int,
    caller: String,
  ) async throws(ConversationFailure)
}

public func conversations(records: any RecordStoring) -> any ConversationServing {
  Conversations(records: records)
}

public extension ConversationServing {
  func view(_ id: DispatchID) async throws(ConversationFailure) -> ConversationView {
    try await view(id, caller: "")
  }

  func showedTheCaller(_ id: DispatchID, count: Int) async throws(ConversationFailure) {
    try await showedTheCaller(id, count: count, caller: "")
  }
}
