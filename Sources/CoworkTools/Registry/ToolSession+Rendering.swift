import CoworkContract
import CoworkMCP
import CoworkToolKit
import Foundation

extension ToolSession {
  func withDirectives(_ result: ToolResult, tool: String) async -> JSON {
    let answered = await naming(whoIsWaiting: statusDirectives(result, tool: tool))
    return Self.carriesConfiguration(tool) ? await notingConfiguration(answered) : answered
  }

  // @use-case:tools.sdk-session.an-ended-dispatch-answers-in-mcp-shape#shape
  /// One dispatch's report in the shape an MCP client shows. Claude Code
  /// shows a model the structured content of a success and the text of an
  /// error, so the text is the structured content as JSON — one document, its
  /// `answer` first. Once the dispatch has ended, a link to its transcript
  /// goes beside it. When `flaggingFailure`, as for a task's ending, the
  /// error flag is set when the worker did not succeed, so the client says it
  /// failed; a read of the record is never flagged, since reading it did not
  /// fail.
  ///
  /// Added to the rendered value, never by rendering it again. A refusal is
  /// left as it is.
  static func report(_ result: ToolResult, flaggingFailure: Bool) -> JSON {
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
    answer["isError"] = .bool(flaggingFailure && state.isUnsuccessfulEnding)
    return .object(answer)
  }

  /// The tools whose answer is one dispatch's report, and so may be its
  /// ending's.
  static func reportsOneDispatch(_ tool: String) -> Bool {
    ["dispatch_status", "dispatch_start", "dispatch_resume", "dispatch_reply"].contains(tool)
  }

  /// The tools that read a dispatch's report and change nothing.
  private static func readsOneDispatch(_ tool: String) -> Bool {
    tool == "dispatch_status"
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
    return Self.adding("waiting-on-you", banner.fields, to: .object(result))
  }

  /// The answer with `key` beside its structured fields. A report's text view
  /// stays its structured content as JSON: the block that mirrored it is
  /// written again from what it now holds. Another tool's text is its own
  /// lines and is left as it was; an answer with no fields is left alone.
  static func adding(_ key: String, _ value: JSON, to answered: JSON) -> JSON {
    guard var result = answered.object, let answer = result["structuredContent"],
          var fields = answer.object else { return answered }
    fields[key] = value
    result["structuredContent"] = .object(fields)
    let mirrored = JSON.string(ToolResult.json(answer))
    if let content = result["content"]?.array {
      result["content"] = .array(content.map { block in
        block["text"] == mirrored ? [
          "type": "text",
          "text": .string(ToolResult.json(.object(fields))),
        ] : block
      })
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
    if tool == "dispatch_start" || tool == "dispatch_resume" {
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
    // @use-case:tools.child.a-parent-reads-a-long-question-whole#payload-keeps-its-key
    let task = fields.removeValue(forKey: "task")?.string
    let answer = ToolResult(
      fields: .object(fields),
      payloadKey: task == nil ? result.payloadKey : "task",
      payload: task ?? result.payload,
    )
    // @use-case:end tools.child.a-parent-reads-a-long-question-whole#payload-keeps-its-key
    return Self.reportsOneDispatch(tool)
      ? Self.report(answer, flaggingFailure: !Self.readsOneDispatch(tool)) : answer.value
  }

  /// The fields a written answer showed. A plain answer carries them in its
  /// result; a completed task's, read through tasks/get, one level further
  /// in; a task that ended cancelled carries no result, and shows them as the
  /// JSON line of its status message, which nothing but cowork writes, since
  /// the text view is one line.
  static func shownFields(_ value: JSON) -> JSON {
    let answer = value["result"]["structuredContent"]
    guard answer == .null else { return answer }
    let task = value["result"]
    // @use-case:tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#cancelled-task-answer
    if task["status"] == "cancelled" {
      let lines = task["statusMessage"].string?.split(separator: "\n") ?? []
      return lines.lazy
        .compactMap { try? JSONDecoder().decode(JSON.self, from: Data($0.utf8)) }
        .first { $0["id"].string != nil } ?? .null
    }
    // @use-case:end tools.sdk-session.a-reply-through-the-sdk-is-acknowledged-only-once-written#cancelled-task-answer
    return task["result"]["structuredContent"]
  }

  func acknowledge(_ value: JSON) async {
    guard acknowledgingRenderedMessages else { return }
    if let batch = value.array {
      for item in batch {
        await acknowledge(item)
      }
      return
    }
    let fields = Self.shownFields(value)
    guard let spelling = fields["id"].string, let id = DispatchID(spelling),
          let count = fields["conversation"]["observed-messages"].integer,
          let observed = Int(exactly: count), observed >= 0 else { return }
    _ = try? await daemon.call(.showed(request: UUID().uuidString, id: id, count: observed))
  }
}
