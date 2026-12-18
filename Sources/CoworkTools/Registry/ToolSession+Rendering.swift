import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import Foundation

extension ToolSession {
  func withDirectives(_ result: ToolResult, tool: String) async -> JSON {
    await naming(whoIsWaiting: statusDirectives(result, tool: tool))
  }

  // @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#shape
  /// One dispatch's report in the shape an MCP client shows. Claude Code
  /// shows a model the structured content of a success and the text of an
  /// error, so the text is the structured content as JSON — one document, its
  /// `answer` first. Once the dispatch has ended, a link to its transcript
  /// goes beside it, and the error flag is set when the worker did not
  /// succeed, so the client says it failed.
  ///
  /// Added to the rendered value, never by rendering it again. A refusal is
  /// left as it is.
  static func report(_ result: ToolResult) -> JSON {
    guard var answer = result.value.object, let structured = answer["structuredContent"],
          var content = answer["content"]?.array, !content.isEmpty else { return result.value }
    content[0] = ["type": "text", "text": .string(ToolResult.json(structured))]
    answer["content"] = .array(content)
    guard let spelling = result.fields["id"].string, let id = DispatchID(spelling),
          let word = result.fields["state"].string, let state = DispatchState(rawValue: word),
          state.isEnding else { return .object(answer) }
    content.append([
      "type": "resource_link",
      "uri": .string(TranscriptResources.uri(id, .stdout)),
      "name": .string(id.value + "/" + WorkerStream.stdout.rawValue),
      "title": "Transcript",
      "description": "The worker's whole transcript: every byte the answer leaves out.",
      "mimeType": "text/plain; charset=utf-8",
    ])
    answer["content"] = .array(content)
    answer["isError"] = .bool(state.isUnsuccessfulEnding)
    return .object(answer)
  }

  /// The tools whose answer is one dispatch's report, and so may be its
  /// ending's.
  private static func reportsOneDispatch(_ tool: String) -> Bool {
    ["dispatch_status", "dispatch_start", "dispatch_resume", "dispatch_reply"].contains(tool)
      || tool.hasPrefix("role_") || tool.hasPrefix("project_role_")
  }

  // @use-case:end tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#shape

  /// The counts and ids of the workers waiting, on the FIRST line of the reply,
  /// because a model reads the top of a tool result and skims the rest — and in
  /// the structured content beside it, so a client never parses prose to branch
  /// on it. The caller's own answer is untouched underneath.
  func naming(whoIsWaiting answered: JSON) async -> JSON {
    guard let waiting, let banner = await waiting.banner(),
          var result = answered.object,
          var content = result["content"]?.array else { return answered }
    content.insert(["type": "text", "text": .string(banner.text)], at: 0)
    result["content"] = .array(content)
    if let answer = result["structuredContent"], var fields = answer.object {
      fields["waiting-on-you"] = banner.fields
      result["structuredContent"] = .object(fields)
      // A report's text view stays its structured content as JSON: the block
      // that mirrored it is written again from what it now holds.
      // Another tool's text is its own lines and is left as it was.
      let mirrored = JSON.string(ToolResult.json(answer))
      content = content.map { block in
        block["text"] == mirrored ? [
          "type": "text",
          "text": .string(ToolResult.json(.object(fields))),
        ] : block
      }
      result["content"] = .array(content)
    }
    return .object(result)
  }

  /// Composed from the answer's RAW fields, never from its rendered structured
  /// content: reading back what a renderer wrote and rebuilding an answer out of
  /// it renders every string a second time, and the renderer's own bidi frame
  /// arrives as `\u{2068}`.
  private func statusDirectives(_ result: ToolResult, tool: String) async -> JSON {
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
        }
      } else {
        fields["status-evidence"] = "unavailable"
      }
    }
    fields.merge(StatusProjection.directives(id, active: fields["next"] != nil)) { _, new in new }
    // Render both views ONCE, preserving the exact payload a caller asked for —
    // it never lived in the fields, so a composer that only read them would drop
    // the one value the caller was promised whole.
    let task = fields.removeValue(forKey: "task")?.string ?? result.payload
    let answer = ToolResult(
      fields: .object(fields),
      payloadKey: task == nil ? result.payloadKey : "task",
      payload: task,
    )
    return Self.reportsOneDispatch(tool) ? Self.report(answer) : answer.value
  }

  func acknowledge(_ value: JSON) async {
    guard acknowledgingRenderedMessages else { return }
    if let batch = value.array {
      for item in batch {
        await acknowledge(item)
      }
      return
    }
    // A plain answer carries its fields in the result; a task's, read through
    // tasks/get, one level further in.
    let answer = value["result"]["structuredContent"]
    let fields = answer == .null ? value["result"]["result"]["structuredContent"] : answer
    guard let spelling = fields["id"].string, let id = DispatchID(spelling),
          let count = fields["conversation"]["observed-messages"].integer,
          let observed = Int(exactly: count), observed >= 0 else { return }
    _ = try? await daemon.call(.showed(request: UUID().uuidString, id: id, count: observed))
  }
}
