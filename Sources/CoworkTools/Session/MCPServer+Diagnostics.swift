import CoworkRecords
import Foundation

extension MCPServer {
  func setLogLevel(_ params: JSON, id: RPCID) async -> JSON {
    guard let raw = params["level"].string, let level = DiagnosticLevel(rawValue: raw) else {
      return RPCReply.error(-32602, "Invalid logging level", id: id.json)
    }
    do { try await introduce() } catch {
      return RPCReply.error(-32001, "Daemon introduction failed", id: id.json)
    }
    logLevel = level
    if diagnosticTask == nil {
      diagnosticTask = Task {
        while !Task.isCancelled, !closed {
          for event in await diagnostics.sample() where logLevel?.permits(event.level) == true {
            await send([
              "jsonrpc": "2.0", "method": "notifications/message",
              "params": [
                "logger": "cowork",
                "level": .string(event.level.rawValue),
                "data": event.data,
              ],
            ])
          }
          do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
      }
    }
    return RPCReply.result([:], id: id.json)
  }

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
}
