import CoworkContract
import CoworkToolKit
import CoworkTransport
import Foundation

/// One dispatch as a status or a task's completion reports it: its record,
/// its conversation, and why the task's wait came back.
struct DispatchReport {
  let daemon: any DaemonCalling

  func answer(
    id: DispatchID,
    wait: Waited?,
    fullTask: Bool = false,
    fullQuestion: Bool = false,
    question: Int? = nil,
    message: Int? = nil,
  ) async throws -> ToolResult {
    let result = try await ask { .status(request: $0, id: id.value) }
    guard case let .status(record) = result else { return WriteResult.refusal(result) }
    var fields = StatusAnswer.fields(record, fullTask: fullTask)
    var journal: ConversationJournal?
    let conversation = try await ask { .conversationStatus(request: $0, id: id) }
    switch conversation {
    case let .conversationStatus(view):
      fields["conversation"] = StatusAnswer.conversation(view, active: record.ending == nil)
      journal = view.journal
    case let .failed(said) where said.word == ConversationFailure.notConversation.word: break
    default: return WriteResult.refusal(conversation)
    }
    if let wait {
      fields["wait"] = WaitAnswer.fields(wait)
    }
    if fullTask, let task = record.task {
      fields["task"] = nil
      return ToolResult(fields: .object(fields), payloadKey: "task", payload: task)
    }
    // @use-case:tools.child.a-parent-reads-a-long-question-whole#rest-and-payload
    // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#one-open-rule
    // One rule for running and ended dispatches: a question is open only
    // while its dispatch runs, as conversation.question shows it.
    let open = record.ending == nil ? journal?.pending : nil
    var openText = open?.text
    if case let .askedItsCaller(question) = wait {
      openText = question.text
    }
    // A read of the open question whole names no call back to itself.
    let readsOpen = fullQuestion && (question == nil || question == open?.number)
    if let openText, QuestionAnswer.isCut(openText), !readsOpen {
      fields["question-rest"] = .string(QuestionAnswer.rest(id))
    }
    // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#one-open-rule
    // The worker's words whole, as a payload: carried exact like the brief,
    // outside the bounded fields, and never read as cowork's own.
    if fullQuestion || message != nil {
      return try whole(
        fields,
        journal: journal,
        open: open,
        question: question,
        message: message,
      )
    }
    // @use-case:end tools.child.a-parent-reads-a-long-question-whole#rest-and-payload
    return ToolResult(fields: .object(fields))
  }

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#whole-by-number
  /// The one thing the worker said that the caller asked for whole, by its
  /// number, whether its dispatch runs or has ended; with no number, the open
  /// question, or an explicit null when none is open.
  private func whole(
    _ fields: [String: JSON],
    journal: ConversationJournal?,
    open: QuestionExchange?,
    question: Int?,
    message: Int?,
  ) throws -> ToolResult {
    if let message {
      guard let messages = journal?.messages, messages.indices.contains(message - 1) else {
        throw ToolFailure(.messageUnknown, "No message " + String(message) + " was sent")
      }
      return ToolResult(
        fields: .object(fields),
        payloadKey: "message",
        payload: messages[message - 1].text,
      )
    }
    if let question {
      guard let asked = journal?.questions.first(where: { $0.number == question }) else {
        throw ToolFailure(.questionUnknown, "No question " + String(question) + " was asked")
      }
      return ToolResult(fields: .object(fields), payloadKey: "question", payload: asked.text)
    }
    guard let open else {
      var fields = fields
      fields["question"] = .null
      return ToolResult(fields: .object(fields))
    }
    return ToolResult(fields: .object(fields), payloadKey: "question", payload: open.text)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#whole-by-number

  private func ask(_ make: (String) -> SessionAsk) async throws -> RegistryResult {
    try Task.checkCancellation()
    return try await daemon.call(make(UUID().uuidString))
  }
}
