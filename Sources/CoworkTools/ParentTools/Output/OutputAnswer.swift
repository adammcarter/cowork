import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport
import Foundation

enum OutputAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try arguments.identifier()
    let source = try WriteArguments.choice(arguments, "source", allowed: [
      "stdout",
      "stderr",
      "teardown",
    ])
    guard let stream = OutputSource(rawValue: source)
    else { throw ToolFailure(.outputSourceInvalid, "invalid output source") }
    let view = try arguments.string("view") ?? "bytes"
    guard view == "bytes" || view == "text"
    else { throw ToolFailure(.outputViewInvalid, "view must be bytes or text") }
    let limit = try pageLimit(arguments)
    let from = try anchor(arguments)
    var offset: Int?
    if let key = try arguments.string("cursor") {
      guard from == .start
      else {
        throw ToolFailure(
          .outputEndWithCursor,
          "from: end reads the end itself; send it without a cursor",
        )
      }
      let cursor = try await context.outputCursors.read(key)
      guard cursor.id == id, cursor.stream == stream,
            cursor.view == view
      else { throw ToolFailure(
        owner: CursorRefusal.invalid("query changed"),
        "query changed",
      ) }
      offset = cursor.offset
    }
    let result = try await context.ask { .output(
      request: $0,
      id: id,
      stream: stream,
      offset: offset,
      limit: limit,
      from: from,
    ) }
    guard case let .output(page) = result else { return WriteResult.refusal(result) }
    return await render(page, id: id, stream: stream, view: view, context: context)
  }

  private static func render(
    _ page: OutputPage,
    id: DispatchID,
    stream: OutputSource,
    view: String,
    context: WriteContext,
  ) async -> ToolResult {
    var fields: [String: JSON] = [
      "id": .string(id.value),
      // Which answer this is. Purged, never captured, lost to a crash,
      // truncated and empty are five different answers, and none of them is
      // an empty page of bytes claiming the worker said nothing.
      "state": .string(page.availability),
      "availability": .string(page.availability),
      // `output` pages the sealed capture as the worker wrote it, and no
      // extractor reaches it; it is always the transcript it is serving.
      "served": "transcript",
      "channel-ending": page.channelEnding.map(JSON.string) ?? .null,
      "complete-suffix": .bool(page.completeSuffix),
      "purge-reason": page.purgeReason.map(JSON.string) ?? .null,
      "bytes-evicted": .string(String(page.droppedBytes)),
      "source": .string(stream.rawValue),
      "offset": .integer(Int64(page.offset)),
      "dropped-bytes": .integer(Int64(page.droppedBytes)),
      "sealed": .bool(page.sealed),
      "redactions": .integer(Int64(page.redactions)),
      "generation": page.generation.map(JSON.string) ?? .null,
      "flushed": .bool(page.flushed),
      "end-cause": page.endCause.map(JSON.string) ?? .null,
      "byte-count": .integer(Int64(page.bytes.count)),
    ]
    if let next = page.nextOffset, page.availability != OutputAvailability.purged.rawValue {
      fields["cursor"] = await .string(context.outputCursors.save(OutputCursor(
        id: id,
        stream: stream,
        view: view,
        offset: next,
      )))
    }
    let payload = view == "bytes" ? page.bytes.base64EncodedString() : String(
      decoding: page.bytes,
      as: UTF8.self,
    )
    fields["encoding"] = .string(view == "bytes" ? "base64" : "utf8-lossy")
    fields["content-encoding"] = .string(view == "bytes" ? "base64" : "none")
    if view == "text" {
      fields["replaced"] = .bool(String(data: page.bytes, encoding: .utf8) == nil)
    }
    return ToolResult(
      fields: .object(fields),
      payloadKey: view == "bytes" ? "content" : "text",
      payload: payload,
    )
  }

  // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#from-argument
  /// Where the page starts when no cursor places it: the first kept byte
  /// unless the caller asks for the end.
  private static func anchor(_ arguments: ReadArguments) throws -> OutputAnchor {
    guard arguments.values["from"] != nil else { return .start }
    let value = try WriteArguments.choice(arguments, "from", allowed: ["start", "end"])
    return OutputAnchor(rawValue: value) ?? .start
  }

  // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#from-argument

  private static func pageLimit(_ arguments: ReadArguments) throws -> Int {
    guard let value = arguments.values["max_bytes"] else { return 65536 }
    guard let limit = value.integer, limit > 0,
          limit <= 1024 * 1024
    else { throw ToolFailure(.outputMaxBytesInvalid, "max_bytes must be 1 through 1048576") }
    return Int(limit)
  }
}
