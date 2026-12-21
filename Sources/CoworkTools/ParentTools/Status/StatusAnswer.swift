import CoworkContract
import CoworkToolKit
import Foundation

enum StatusAnswer {
  /// A short caller value's escaped content budget, framing excluded. It matches
  /// the echo ceiling every other untrusted string is held to, so a backend name
  /// or a tag cannot be the one field that outgrows a page.
  static let shortFieldBytes = 256

  static func fields(
    _ record: Record,
    fullTask: Bool = false,
    preview: Bool = false,
  ) -> [String: JSON] {
    var fields: [String: JSON] = [
      "id": .string(record.id.value), "state": .string(record.state.rawValue),
      "backend": .string(record.backend), "intent": .string(record.intent),
      "backend-display": RenderedField(record.backend, within: shortFieldBytes).display,
      "intent-display": RenderedField(record.intent, within: shortFieldBytes).display,
      "session": .string(record.origin.session),
      "started-at": .string(record.startedAt.ISO8601Format()),
      "completed": .bool(record.completion != nil),
      // Beside the state, never inside it: a caller decides whether to trust
      // the result and, separately, whether to go hunting for a leak.
      "containment": .string(record.containment.description),
    ]
    // One vocabulary across both read surfaces. What is KEPT is the transcript
    // on every path now — what the worker wrote, as it wrote it — so `served`
    // says so on every path. It used to depend on how the worker was attached,
    // which made one row describe itself two ways depending on how it happened
    // to be launched.
    //
    // `extractor` names the rule that chose the answer. It runs on every
    // path: a piped stream is read through it as it arrives, a kept one once
    // its worker has ended.
    let extractor = record.outputRule.flatMap { $0 == "raw" ? nil : $0 }
    fields["served"] = .string("transcript")
    fields["extractor"] = extractor.map(JSON.string) ?? .null
    if let pid = record.pid {
      fields["pid"] = .integer(Int64(pid))
    }
    if let tags = record.tags {
      fields["tags"] = .array(tags.map(JSON.string))
      fields["tags-display"] = .array(tags.map {
        RenderedField($0, within: shortFieldBytes).display
      })
    }
    if let ending = record.ending {
      fields["ended-at"] = .string(ending.at.ISO8601Format())
      if let status = ending.exitStatus {
        fields["exit-status"] = .integer(Int64(status))
      }
      if let reason = ending.reason {
        fields["reason"] = .string(reason)
      }
      // What the extractor made of the transcript, when the row declared one.
      // Its own budget when one record is read, because it is what the caller
      // came for; the task preview's in a page, because one row in a page must
      // not be able to spend the whole page's ceiling. A caller that wants
      // every byte reads the transcript through `dispatch_output`.
      fields.merge(answerFields(ending.answer, of: record.id, preview: preview)) { _, new in new }
    }
    if let fault = record.settlementFault {
      fields["settlement-fault"] = .string(fault)
    }
    // Cowork's own word for the carrier's fate, in a key only cowork writes.
    if let cleanup = record.completion?.standingCleanup {
      fields["standing-cleanup"] = .string(cleanup.rawValue)
    }
    let projected = StatusProjection.fields(record, fullTask: fullTask, preview: preview)
    fields.merge(projected) { _, new in new }
    return fields
  }

  /// The extracted answer, rendered under its own budget.
  ///
  /// Always present as a key, `null` when the row named no extractor or its
  /// stream yielded nothing — an absent key would leave a caller unable to tell
  /// "no answer" from "this build does not report one".
  ///
  /// Called `answer` so it is the first key of a sorted answer, the one a model
  /// reads first; escaped and bounded like every worker string, but unframed,
  /// because it is read inside a JSON string rather than as a row; its line
  /// feeds and tabs travel as themselves for the same reason.
  ///
  /// Read on purpose it has `StatusProjection.answerBytes` and no character
  /// cap, and a cut one names the call that reads the end of the transcript
  /// in `answer-rest`. In a page it is held to the task preview.
  private static func answerFields(
    _ answer: String?,
    of id: DispatchID,
    preview: Bool,
  ) -> [String: JSON] {
    guard let answer else {
      return [
        "answer": .null,
        "answer-bytes": .null,
        "answer-truncated": .bool(false),
        "answer-bound-by": "unavailable",
      ]
    }
    let rendered = RenderedField(
      answer,
      characters: preview ? StatusProjection.taskCharacters : .max,
      within: preview ? StatusProjection.taskPreviewBytes : StatusProjection.answerBytes,
      keepingLayout: true,
    )
    var fields: [String: JSON] = [
      "answer": rendered.unframed,
      "answer-bytes": .integer(Int64(rendered.rawBytes)),
      "answer-truncated": .bool(rendered.truncated),
      "answer-bound-by": .string(rendered.boundBy.rawValue),
    ]
    if rendered.truncated, !preview {
      fields["answer-rest"] = .string(StatusProjection.call("dispatch_output", arguments: [
        "id": .string(id.value), "source": "stdout", "from": "end", "view": "text",
      ]))
    }
    return fields
  }

  static func conversation(_ view: ConversationView, active: Bool) -> JSON {
    let journal = view.journal
    // @use-case:tools.child.a-long-conversation-still-answers#listing
    let messages = ConversationWindow.newest(journal.messages.count) {
      message($0, journal.messages[$0 - 1])
    }
    let questions = ConversationWindow.newest(journal.questions.count) {
      question(journal.questions[$0 - 1])
    }
    // @use-case:end tools.child.a-long-conversation-still-answers#listing
    var fields: [String: JSON] = [
      "turn": .integer(Int64(journal.turn)), "phase": .string(journal.phase.rawValue),
      "unread-messages": .integer(Int64(view.unreadMessages)),
      "observed-messages": .integer(Int64(journal.messages.count)),
      "messages": .array(messages.items),
      "questions": .array(questions.items),
      "driver-available": .bool(active && view.driverAvailable),
      "transfer-failed": .bool(view.transferFailed),
    ]
    // @use-case:tools.child.a-long-conversation-still-answers#where-each-list-starts
    // Said only when a list was cut, so a conversation that fits reads
    // exactly as it always did.
    if messages.first > 1 {
      fields["first-listed-message"] = .integer(Int64(messages.first))
    }
    if questions.first > 1 {
      fields["observed-questions"] = .integer(Int64(journal.questions.count))
      fields["first-listed-question"] = .integer(Int64(questions.first))
    }
    // @use-case:end tools.child.a-long-conversation-still-answers#where-each-list-starts
    if active, journal.phase == .awaiting {
      fields["expected_turn_id"] = .integer(Int64(journal.turn))
    }
    if active, let question = journal.pending {
      // @use-case:tools.child.a-parent-reads-a-long-question-whole#conversation-question
      fields["question"] = .object(QuestionAnswer.fields(
        number: question.number,
        text: question.text,
      ))
      // @use-case:end tools.child.a-parent-reads-a-long-question-whole#conversation-question
    }
    return .object(fields)
  }

  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#message-facts
  /// One message as the parent reads it in a list: its number, its echo and
  /// the facts about its raw length, exactly as a question says them.
  private static func message(_ number: Int, _ message: ConversationMessage) -> JSON {
    var fields = WorkerText.fields(number: number, text: message.text)
    fields["kind"] = .string(message.kind.rawValue)
    if let tool = message.tool {
      fields["tool"] = .string(tool)
    }
    if let reason = message.reason {
      fields["reason"] = .string(reason)
    }
    return .object(fields)
  }

  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#message-facts

  // @use-case:tools.child.a-parent-reads-a-long-question-whole#conversation-questions
  private static func question(_ question: QuestionExchange) -> JSON {
    var fields = QuestionAnswer.fields(number: question.number, text: question.text)
    fields["answer"] = question.answer.map(JSON.string) ?? .null
    return .object(fields)
  }
  // @use-case:end tools.child.a-parent-reads-a-long-question-whole#conversation-questions
}
