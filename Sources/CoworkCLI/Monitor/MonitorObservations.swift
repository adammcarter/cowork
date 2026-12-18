import CoworkRecords
import CoworkToolKit
import CoworkTools

struct MonitorObservations {
  var messages: [DispatchID: Int] = [:]
  var questions: [DispatchID: Int] = [:]

  // @use-case:binary.monitor.observes-questions-and-messages#code
  mutating func observe(_ record: Record, events: MonitorEvents) async throws -> Bool {
    guard let journal = record.conversation else { return false }
    let asking = try await question(record, journal: journal, events: events)
    for message in journal.messages.dropFirst(messages[record.id] ?? 0) {
      try await events.emit(Self.event(message, id: record.id))
    }
    messages[record.id] = journal.messages.count
    return asking
  }

  // @use-case:end binary.monitor.observes-questions-and-messages#code

  private mutating func question(
    _ record: Record,
    journal: ConversationJournal,
    events: MonitorEvents,
  ) async throws -> Bool {
    guard record.ending == nil, let question = journal.pending,
          questions[record.id] != question.number else { return false }
    questions[record.id] = question.number
    try await events.emit([
      "event": "worker-question", "id": .string(record.id.value),
      "text": .string(question.text), "question": .integer(Int64(question.number)),
    ])
    try await events.emit([
      "event": "worker-question-id", "id": .string(record.id.value),
      "question": .integer(Int64(question.number)),
    ])
    let call: JSON = ["tool": "dispatch_reply", "arguments": [
      "id": .string(record.id.value), "answers_question": .integer(Int64(question.number)),
      "message": "<your answer — cowork has no basis to compose one>",
    ]]
    try await events.emit([
      "event": "worker-question-answer-with", "tool": "dispatch_reply",
      "id": .string(record.id.value), "answers_question": .integer(Int64(question.number)),
      "call": .string(String(decoding: call.bytes(), as: UTF8.self)),
    ])
    return true
  }

  /// A denial is its own event, not a message with an unlucky prefix: somebody
  /// watching a run wants to see the block, and a filter on `worker-message`
  /// would bury it among everything else the worker chose to say.
  private static func event(_ message: ConversationMessage, id: DispatchID) -> JSON {
    switch message.kind {
    case .note:
      [
        "event": "worker-message", "id": .string(id.value),
        "level": "info", "text": .string(message.text),
      ]
    case .denied:
      [
        "event": "denied", "id": .string(id.value),
        "level": "warn", "text": .string(message.text),
        "tool": .string(message.tool ?? ""), "reason": .string(message.reason ?? ""),
      ]
    }
  }
}
