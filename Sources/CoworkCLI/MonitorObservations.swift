import CoworkRecords
import CoworkToolKit
import CoworkTools

struct MonitorObservations {
  var messages: [DispatchID: Int] = [:]
  var questions: [DispatchID: Int] = [:]

  mutating func observe(_ record: Record, events: MonitorEvents) async throws -> Bool {
    guard let journal = record.conversation else { return false }
    for text in journal.messages.dropFirst(messages[record.id] ?? 0) {
      try await events.emit([
        "event": "worker-message", "id": .string(record.id.value),
        "level": "info", "text": .string(text),
      ])
    }
    messages[record.id] = journal.messages.count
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
}
