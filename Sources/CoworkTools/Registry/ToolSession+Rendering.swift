import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation

extension ToolSession {
  /// Composed from the answer's RAW fields, never from its rendered structured
  /// content: reading back what a renderer wrote and rebuilding an answer out of
  /// it renders every string a second time, and the renderer's own bidi frame
  /// arrives as `\u{2068}`.
  func withDirectives(_ result: ToolResult, tool: String) async -> JSON {
    guard var fields = result.fields.object,
          fields["next-for"] != nil, let spelling = fields["id"]?.string,
          let id = DispatchID(spelling) else { return result.value }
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
    // Render both views ONCE, preserving the exact payload a caller asked for —
    // it never lived in the fields, so a composer that only read them would drop
    // the one value the caller was promised whole.
    let task = fields.removeValue(forKey: "task")?.string ?? result.payload
    return ToolResult(
      fields: .object(fields),
      payloadKey: task == nil ? result.payloadKey : "task",
      payload: task,
    ).value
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
