import CoworkContract
import CoworkFiles
import CoworkToolKit
import Foundation

/// The adapted v2 projection reports only evidence present in the durable record.
enum StatusProjection {
  /// The task head's escaped content budget when ONE record is being read on
  /// purpose, framing excluded.
  static let taskHeadBytes = 4096
  /// The task preview's budget in a page, where the row competes with every
  /// other row for the answer ceiling. A page budget in front of an unbounded
  /// row is not a budget.
  static let taskPreviewBytes = 256
  /// The whole-`Character` cap a head is recognisable at.
  static let taskCharacters = 280
  /// A worker's answer's escaped content budget when one record is read: the
  /// answer is what the caller came for, so it is sized for paragraphs and
  /// pages rather than a recognisable head. Claude Code saves a foreground
  /// result over 50,000 characters to a file and warns past 10,000 tokens, so
  /// 32 KiB with the status facts beside it stays inline and readable.
  static let answerBytes = 32 * 1024

  static func fields(_ record: Record, fullTask: Bool, preview: Bool = false) -> [String: JSON] {
    var fields = directives(record.id, active: record.ending == nil)
    fields["isolated-home"] = .string(record.launchFacts?.isolatedHome.map {
      DirectoryIdentity(path: $0.path, device: $0.device, inode: $0.inode).isPresent
        ? "retained" : "removed"
    } ?? "absent")
    fields["contract-version"] = "cowork/2"
    fields["task-info"] = .string(call("dispatch_status", arguments: [
      "id": .string(record.id.value),
      "detail": "with_full_task",
    ]))
    fields.merge(taskFields(record.task, exact: fullTask, preview: preview)) { _, new in new }
    if let facts = record.launchFacts {
      fields.merge(launchFacts(facts)) { _, new in new }
    }
    if let report = record.declaredOutcome {
      fields["declared-outcome"] = .string(report.outcome.rawValue)
      fields["declared-summary"] = .string(report.summary)
      fields["deliverables"] = .array(report.deliverables.map { [
        "name": .string($0.name),
        "detail": .string($0.detail),
      ] })
    }
    if let ending = record.ending {
      fields["verdict"] = .string(ending.state.rawValue)
      fields["verdict-source"] = "record.ending"
    }
    fields["continuation-handle"] = .string(record.continuation == nil ? "absent" : "present")
    if let proven = record.predecessorInheritanceProven {
      fields["predecessor-inheritance-proven"] = .bool(proven)
      fields["continuation-handle-sent"] = "present"
    }
    fields.merge(continuation(record)) { _, new in new }
    return fields
  }

  /// The frozen launch choices, and what the workspace grant bought.
  private static func launchFacts(_ facts: LaunchFacts) -> [String: JSON] {
    var fields: [String: JSON] = [:]
    fields["model"] = facts.model.map(JSON.string) ?? .null
    fields["effort"] = facts.effort.map(JSON.string) ?? .null
    fields["workspace"] = facts.workspace.map(JSON.string) ?? .null
    if let workspace = facts.workspace {
      let rendered = RenderedField(workspace, within: StatusAnswer.shortFieldBytes)
      fields["workspace-display"] = rendered.display
      fields["workspace-truncated"] = .bool(rendered.truncated)
    } else {
      fields["workspace-display"] = .null
      fields["workspace-truncated"] = .bool(false)
    }
    // What the grant BOUGHT, read off the recorded route and never off the
    // presence of a model or the shape of a backend name. A CLI grant buys
    // the place the worker started, which is not a sandbox. A dispatch
    // holding no grant — an endpoint holds none — is given no word for one:
    // a guessed boundary is worse than an absent one.
    if facts.workspace != nil, facts.provider == nil {
      fields["workspace-semantics"] = "cwd_only"
    }
    fields["current-fingerprint"] = .string(facts.backendFingerprint)
    // Two separate facts: what the row said it does, and what this dispatch
    // asked for. Collapsing them would hide which of the two consented.
    fields["approval-declared"] = facts.approvalDeclared.map(JSON.string) ?? .null
    fields["approval-requested"] = facts.approvalRequested.map(JSON.string) ?? .null
    fields["standing-rule"] = facts.standingRule.map(JSON.string) ?? .null
    return fields
  }

  /// What was attempted and what was established, as two separate facts.
  ///
  /// Neither handle is ever published. The one cowork sent and the one that came
  /// back are both capabilities against a conversation the caller never asked
  /// for; presence, absence and the comparison of the two are what a reader
  /// needs, and all a reader gets.
  private static func continuation(_ record: Record) -> [String: JSON] {
    guard let attempt = record.launchFacts?.continuationAttempt else { return [:] }
    var fields: [String: JSON] = [
      // @use-case:tools.resume.a-follow-up-names-its-predecessor#named
      "predecessor": .string(attempt.predecessor.value),
      // @use-case:end tools.resume.a-follow-up-names-its-predecessor#named
      "continuation-handle-sent": "present",
      "continuation-handle-returned": .string(record.continuation == nil ? "absent" : "present"),
      "continuation-verdict": .string((record.continuationVerdict ?? .unwitnessed).rawValue),
    ]
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#acknowledged-change-rendered
    fields["acknowledged-change"] = attempt.acknowledged.map { .string($0.description) } ?? .null
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#acknowledged-change-rendered
    return fields
  }

  static func minted(_ id: DispatchID, intent: String) -> [String: JSON] {
    var fields = directives(id, active: true)
    fields["id"] = .string(id.value)
    fields["intent-display"] = RenderedField(intent, within: StatusAnswer.shortFieldBytes).display
    fields["contract-version"] = "cowork/2"
    return fields
  }

  /// The follow-up a caller holding no task is given: a tool call, never a
  /// shell command. While the dispatch runs, `next` reads its status again;
  /// once it has ended there is nothing to follow up, and `next` is absent.
  static func directives(_ id: DispatchID, active: Bool) -> [String: JSON] {
    var fields: [String: JSON] = ["next-for": .string(id.value)]
    guard active else { return fields }
    fields["next"] = .string(call("dispatch_status", arguments: ["id": .string(id.value)]))
    return fields
  }

  static func call(_ tool: String, arguments: JSON) -> String {
    let value: JSON = ["tool": .string(tool), "arguments": arguments]
    return String(decoding: (try? value.bytes()) ?? [], as: UTF8.self)
  }

  /// The task, rendered once and reported on in RAW units.
  ///
  /// The counts beside the head describe the value, never the rendering: a task
  /// that fits raw and overflows escaped is truncated, and says so, while its
  /// byte and scalar counts still name what is actually stored. Reporting the
  /// rendering's own length would tell a caller a task is longer than it is
  /// every time one control character appears in it.
  private static func taskFields(_ task: String?, exact: Bool, preview: Bool) -> [String: JSON] {
    guard let task else {
      return [
        "task-display": .null,
        "task-characters": .null,
        "task-elided-characters": .null,
        "task-scalars": .null,
        "task-bytes": .null,
        "task-truncated": .bool(false),
        "task-bound-by": "unavailable",
      ]
    }
    let rendered = RenderedField(
      task,
      characters: taskCharacters,
      within: preview ? taskPreviewBytes : taskHeadBytes,
    )
    var fields: [String: JSON] = [
      "task-display": rendered.display,
      "task-characters": .integer(Int64(rendered.rawCharacters)),
      "task-elided-characters": .integer(Int64(rendered.charactersElided)),
      "task-scalars": .integer(Int64(rendered.rawScalars)),
      "task-bytes": .integer(Int64(rendered.rawBytes)),
      "task-truncated": .bool(rendered.truncated),
      "task-bound-by": .string(rendered.boundBy.rawValue),
    ]
    if exact {
      fields["task"] = .string(task)
    }
    return fields
  }
}
