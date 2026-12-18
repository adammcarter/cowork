import CoworkRecords
import CoworkRegistry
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
    // `extractor` is narrower: it names a rule that RAN. An explicitly
    // detached worker writes kernel streams cowork never reads through a
    // parser (decision 10), so nothing extracted its answer whatever its row
    // declared, and naming a rule there would credit an extraction that never
    // happened. Provenance, not attachment, is the test — an attachment that
    // merely resolved to detached is read through the parser like any other.
    let kernelWritten = record.launchFacts?.workers == "detached"
      && record.launchFacts?.attachmentProvenance == .explicit
    let extractor = kernelWritten
      ? nil
      : record.outputRule.flatMap { $0 == "raw" ? nil : $0 }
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
    var fields: [String: JSON] = [
      "turn": .integer(Int64(journal.turn)), "phase": .string(journal.phase.rawValue),
      "unread-messages": .integer(Int64(view.unreadMessages)),
      "observed-messages": .integer(Int64(journal.messages.count)),
      "messages": .array(journal.messages.map { message in
        var fields: [String: JSON] = [
          "kind": .string(message.kind.rawValue), "text": .string(message.text),
        ]
        if let tool = message.tool {
          fields["tool"] = .string(tool)
        }
        if let reason = message.reason {
          fields["reason"] = .string(reason)
        }
        return .object(fields)
      }),
      "questions": .array(journal.questions.map {
        [
          "number": .integer(Int64($0.number)),
          "text": .string($0.text),
          "answer": $0.answer.map(JSON.string) ?? .null,
        ]
      }),
      "driver-available": .bool(active && view.driverAvailable),
      "transfer-failed": .bool(view.transferFailed),
    ]
    if active, journal.phase == .awaiting {
      fields["expected_turn_id"] = .integer(Int64(journal.turn))
    }
    if active, let question = journal.pending {
      fields["question"] = [
        "number": .integer(Int64(question.number)),
        "text": .string(question.text),
      ]
    }
    return .object(fields)
  }
}
