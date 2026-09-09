import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Foundation

/// The adapted v2 projection reports only evidence present in the durable record.
enum StatusProjection {
  static func fields(_ record: Record, fullTask: Bool) -> [String: JSON] {
    var fields = directives(record.id, active: record.ending == nil)
    fields["isolated-home"] = .string(record.launchFacts?.isolatedHome.map {
      $0.isPresent ? "retained" : "removed"
    } ?? "absent")
    fields["contract-version"] = "cowork-next/2"
    fields["task-info"] = .string(call("dispatch_status", arguments: [
      "id": .string(record.id.value),
      "detail": "with_full_task",
    ]))
    fields.merge(taskFields(record.task, exact: fullTask)) { _, new in new }
    if let facts = record.launchFacts {
      fields["model"] = facts.model.map(JSON.string) ?? .null
      fields["effort"] = facts.effort.map(JSON.string) ?? .null
      fields["workspace"] = facts.workspace.map(JSON.string) ?? .null
      fields["workspace-semantics"] = .string(facts.workspace == nil ? "unconfined" : "granted")
      fields["current-fingerprint"] = .string(facts.backendFingerprint)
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
    return fields
  }

  static func minted(_ id: DispatchID, intent: String) -> [String: JSON] {
    var fields = directives(id, active: true)
    fields["id"] = .string(id.value)
    fields["intent-display"] = .string(intent)
    fields["contract-version"] = "cowork-next/2"
    return fields
  }

  static func directives(
    _ id: DispatchID,
    active: Bool,
    records: String? = nil,
    session: String? = nil,
    executable: String = ThisProcess().executablePath,
  ) -> [String: JSON] {
    var fields: [String: JSON] = ["next-for": .string(id.value)]
    guard active else { return fields }
    fields["next"] = .string(call("dispatch_wait", arguments: ["id": .string(id.value)]))
    let root = records.map(quote) ?? "\"${COWORK_RECORDS:?set the records root}\""
    let monitor = quote(executable) + " monitor " + quote(id.value) + " --records " + root
    fields["monitor"] = .string(monitor)
    fields["monitor-bound"] = .string(monitor + " --for 60s")
    if let session {
      fields["monitor-session"] =
        .string(quote(executable) + " monitor --session " + quote(session) + " --records " + root)
    }
    return fields
  }

  static func call(_ tool: String, arguments: JSON) -> String {
    let value: JSON = ["tool": .string(tool), "arguments": arguments]
    return String(decoding: (try? value.bytes()) ?? [], as: UTF8.self)
  }

  private static func quote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private static func taskFields(_ task: String?, exact: Bool) -> [String: JSON] {
    guard let task else {
      return [
        "task-display": .null,
        "task-characters": .null,
        "task-elided-characters": .null,
        "task-bound-by": "unavailable",
      ]
    }
    var head = ""
    var count = 0
    var bound = "none"
    for character in task {
      if count == 280 {
        bound = "characters"
        break
      }
      if head.utf8.count + String(character).utf8.count > 4096 {
        bound = "bytes"
        break
      }
      head.append(character)
      count += 1
    }
    var fields: [String: JSON] = [
      "task-display": .string(head),
      "task-characters": .integer(Int64(task.count)),
      "task-elided-characters": .integer(Int64(task.count - count)),
      "task-bound-by": .string(bound),
    ]
    if exact {
      fields["task"] = .string(task)
    }
    return fields
  }
}
