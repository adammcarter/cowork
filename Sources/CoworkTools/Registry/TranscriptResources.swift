import CoworkContract
import CoworkFailures
import CoworkMCP
import CoworkToolKit
import CoworkTransport
import Foundation

actor TranscriptResources: ResourceServing, FailureRefusing {
  nonisolated var templates: JSON {
    let described = "Retained stdout or stderr; read the header before the payload."
    return ["resourceTemplates": [[
      "uriTemplate": .string(Self.uriTemplate),
      "name": "dispatch-transcript",
      "description": .string(tasks == nil ? described : described + " " + Self.acceptingTasks),
      "mimeType": "text/plain; charset=utf-8",
    ]]]
  }

  /// The one template a transcript address is written to.
  static let uriTemplate = "cowork://dispatch/{id}/{channel}"

  let daemon: any DaemonCalling
  let session: String
  /// Reads a task id in an address as its dispatch; nil where only a
  /// dispatch id names a transcript.
  let tasks: (any TaskResolving)?
  let failures: any FailureReporting
  let cursors = ReadCursors()

  init(
    daemon: any DaemonCalling,
    session: String,
    tasks: (any TaskResolving)? = nil,
    failures: any FailureReporting = SessionFailureLines(),
  ) {
    self.daemon = daemon
    self.session = session
    self.tasks = tasks
    self.failures = failures
  }

  func list(cursor value: JSON?) async throws(ResourceRefusal) -> JSON {
    var cursor: ReadCursor?
    if let value {
      guard let key = value.string else { throw Self.invalid }
      do {
        cursor = try await cursors.read(key, tool: "resources", fingerprint: .string(session))
      } catch {
        throw Self.invalid
      }
    }
    let result: RegistryResult
    do {
      result = try await daemon.call(.list(
        request: UUID().uuidString,
        filter: LedgerFilter(session: session),
        token: cursor?.token,
        offset: cursor?.offset,
        limit: 25,
      ))
    } catch is ToolFailure {
      throw Self.invalid
    } catch {
      throw Self.inventoryUnavailable
    }
    guard case let .listed(token, records, offset, refusals) = result, refusals.isEmpty
    else { throw Self.inventoryUnavailable }
    var fields: [String: JSON] = ["resources": .array(records.flatMap { record in
      [WorkerStream.stdout, .stderr].map { stream in
        Self.entry(record, stream)
      }
    })]
    if let offset {
      guard offset > (cursor?.offset ?? 0), !token.isEmpty else {
        throw ResourceRefusal(code: -32603, message: "Transcript inventory did not advance")
      }
      fields["nextCursor"] = await .string(cursors.retain(ReadCursor(
        tool: "resources",
        fingerprint: .string(session),
        token: token,
        offset: offset,
      )))
    }
    return .object(fields)
  }

  func read(uri value: JSON) async throws(ResourceRefusal) -> JSON {
    guard let uri = value.string else { throw Self.invalid }
    let address = try await address(of: uri)
    let result: RegistryResult
    do {
      result = try await daemon.call(.output(
        request: UUID().uuidString,
        id: address.id,
        stream: address.stream == .stdout ? .stdout : .stderr,
        offset: nil,
        limit: 65536,
      ))
    } catch {
      throw await unavailable(error)
    }
    switch result {
    case let .output(page):
      // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#sealed-transcript
      let contents = Self.contents(page, uri: uri, address: address)
      guard Self.isWhole(page) else { return ["contents": .array(contents)] }
      return [
        "contents": .array(contents),
        "ttlMs": .integer(Self.wholeTranscriptLifetimeMilliseconds),
        "cacheScope": "private",
      ]
    // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#sealed-transcript
    case let .failed(said) where said.word == LedgerFailure.notFound(address.id).word:
      throw ResourceRefusal(code: -32002, message: "No such transcript")
    case let .failed(said):
      throw Self.unavailable(said)
    default:
      throw Self.transcriptUnavailable
    }
  }

  // @use-case:tools.sdk-session.every-parent-tool-accepts-a-task-id#transcript
  /// The address a URI names. A task id in it, where tasks are read, stands
  /// for the dispatch its note names; an unknown one is refused by its closed
  /// word and anything else that is not an address asks the daemon nothing.
  private func address(of uri: String) async throws(ResourceRefusal) -> TranscriptAddress {
    if let address = TranscriptAddress(uri) {
      return address
    }
    guard let tasks, let parts = TranscriptAddress.parts(of: uri),
          let task = TaskID(parts.name) else { throw Self.invalid }
    switch await tasks.dispatch(watchedBy: task) {
    case let .dispatch(id):
      return TranscriptAddress(id: id, stream: parts.stream)
    case let .refused(.failed(said)) where said.word == DaemonRefusal.taskUnknown.word:
      throw ResourceRefusal(code: -32002, message: "task.unknown")
    case let .refused(.failed(said)):
      throw Self.unavailable(said)
    case let .unreachable(error):
      throw await unavailable(error)
    case .refused:
      throw Self.transcriptUnavailable
    }
  }

  // @use-case:end tools.sdk-session.every-parent-tool-accepts-a-task-id#transcript

  private static let acceptingTasks =
    "{id} is a dispatch id, or a task id standing for the dispatch its task watches."

  private static let invalid = ResourceRefusal(
    code: -32602,
    message: "Invalid transcript URI or resource cursor",
  )

  private static let inventoryUnavailable = ResourceRefusal(
    code: -32603,
    message: "Transcript inventory unavailable",
  )

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#resource-word
  /// A transcript the daemon would not give, refused by the word it said.
  private static func unavailable(_ said: SaidFailure) -> ResourceRefusal {
    ResourceRefusal(code: -32603, message: said.spoken)
  }

  /// A transcript the daemon could not be asked for, refused by the word of
  /// what went wrong; anything it knows besides is written down.
  private func unavailable(_ error: any Error) async -> ResourceRefusal {
    let failure = naming(error)
    await writeDown(failure)
    return ResourceRefusal(code: -32603, message: failure.said.spoken)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#resource-word

  private static let transcriptUnavailable = ResourceRefusal(
    code: -32603,
    message: "Transcript unavailable",
  )

  // @use-case:tools.sdk-session.every-listed-transcript-says-what-it-is#entry-details
  /// One stream's entry in a listing: its address, a title a person can read
  /// and a one-line description, and, once settlement has sealed the output,
  /// when it last changed. Only what the record holds: it has no byte count,
  /// so no size is given.
  private static func entry(_ record: Record, _ stream: WorkerStream) -> JSON {
    let intent = RenderedField(record.intent, within: StatusAnswer.shortFieldBytes).display
    let named = stream == .stdout ? "Standard output" : "Standard error"
    var fields: [String: JSON] = [
      "uri": .string(uri(record.id, stream)),
      "name": .string(record.id.value + "/" + stream.rawValue),
      "title": .string((intent.string ?? "") + " · " + stream.rawValue),
      "description": .string(
        named + " of dispatch " + record.id.value + ", as cowork keeps it; "
          + "read the header before the payload.",
      ),
      "mimeType": "text/plain; charset=utf-8",
    ]
    if let completion = record.completion {
      fields["annotations"] = ["lastModified": .string(completion.at.ISO8601Format())]
    }
    return .object(fields)
  }

  // @use-case:end tools.sdk-session.every-listed-transcript-says-what-it-is#entry-details

  /// The address of one dispatch's retained stream.
  static func uri(_ id: DispatchID, _ stream: WorkerStream) -> String {
    "cowork://dispatch/" + id.value + "/" + stream.rawValue
  }

  // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#sealed-transcript
  /// How long a client may reuse a transcript read whole once it is sealed:
  /// those bytes can no longer change. Any other read is stale at once.
  private static let wholeTranscriptLifetimeMilliseconds: Int64 = 3_600_000

  /// A page holding every byte of a transcript that can no longer grow.
  private static func isWhole(_ page: OutputPage) -> Bool {
    page.droppedBytes == 0 && page.nextOffset == nil && page.sealed
  }

  // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#sealed-transcript

  private static func contents(
    _ page: OutputPage,
    uri: String,
    address: TranscriptAddress,
  ) -> [JSON] {
    let whole = isWhole(page)
    var header = "state: available\nwhole: \(whole)\nsealed: \(page.sealed)\n"
      + "offset: \(page.offset)\ndropped-bytes: \(page.droppedBytes)\nbytes: \(page.bytes.count)"
    header += "\nserved-from: head"
    if !whole {
      header += "\nnext: " + StatusProjection.call("dispatch_output", arguments: [
        "id": .string(address.id.value),
        "source": .string(address.stream.rawValue),
        "view": "bytes",
        "max_bytes": 65536,
      ])
    }
    var payload: [String: JSON] = [
      "uri": .string(uri), "_meta": ["cowork.dev/part": "payload"],
    ]
    if let text = String(data: page.bytes, encoding: .utf8) {
      payload["text"] = .string(text)
      payload["mimeType"] = "text/plain; charset=utf-8"
    } else {
      payload["blob"] = .string(page.bytes.base64EncodedString())
      payload["mimeType"] = "application/octet-stream"
    }
    return [
      [
        "uri": .string(uri),
        "text": .string(header),
        "mimeType": "text/plain; charset=utf-8",
        "_meta": ["cowork.dev/part": "header"],
      ],
      .object(payload),
    ]
  }
}
