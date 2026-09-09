import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation

extension ToolSession {
  func withDirectives(_ value: JSON, tool: String) async -> JSON {
    guard var result = value.object, var fields = value["structuredContent"].object,
          fields["next-for"] != nil, let spelling = fields["id"]?.string,
          let id = DispatchID(spelling) else { return value }
    if tool == "dispatch_start" || tool == "dispatch_resume" || tool.hasPrefix("role_")
      || tool.hasPrefix("project_role_")
    {
      if let reply = try? await daemon.call(.status(request: UUID().uuidString, id: id.value)),
         case let .status(record) = reply
      {
        fields.merge(StatusAnswer.fields(record)) { _, new in new }
        if record.ending != nil {
          fields["next"] = nil
          fields["monitor"] = nil
          fields["monitor-bound"] = nil
        }
      } else {
        fields["status-evidence"] = "unavailable"
      }
    }
    fields.merge(StatusProjection.directives(
      id, active: fields["next"] != nil, records: hello.recordsPath, session: hello.origin.session,
    )) { _, new in new }
    // Re-render both views, preserving the explicitly requested exact payload.
    let task = fields.removeValue(forKey: "task")?.string
    result = ToolResult(
      fields: .object(fields),
      payloadKey: task == nil ? nil : "task",
      payload: task,
    ).value.object ?? result
    return .object(result)
  }

  func acknowledge(_ value: JSON) async {
    guard acknowledgingRenderedMessages else { return }
    if let batch = value.array {
      for item in batch {
        await acknowledge(item)
      }
      return
    }
    let fields = value["result"]["structuredContent"]
    guard let spelling = fields["id"].string, let id = DispatchID(spelling),
          let count = fields["conversation"]["observed-messages"].integer,
          let observed = Int(exactly: count), observed >= 0 else { return }
    _ = try? await daemon.call(.showed(request: UUID().uuidString, id: id, count: observed))
  }
}
