import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport
import Foundation

actor TranscriptResources: ResourceServing {
  nonisolated var templates: JSON {
    let described = "Retained stdout or stderr; read the header before the payload."
    return ["resourceTemplates": [[
      "uriTemplate": "cowork://dispatch/{id}/{channel}",
      "name": "dispatch-transcript",
      "description": .string(tasks == nil ? described : described + " " + Self.acceptingTasks),
      "mimeType": "text/plain; charset=utf-8",
    ]]]
  }

  let daemon: any DaemonCalling
  let session: String
  /// Reads a task id in an address as its dispatch; nil where only a
  /// dispatch id names a transcript.
  let tasks: (any TaskResolving)?
  let cursors = ReadCursors()

  init(
    daemon: any DaemonCalling,
    session: String,
    tasks: (any TaskResolving)? = nil,
  ) {
    self.daemon = daemon
    self.session = session
    self.tasks = tasks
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
        [
          "uri": .string(Self.uri(record.id, stream)),
          "name": .string(record.id.value + "/" + stream.rawValue),
          "mimeType": "text/plain; charset=utf-8",
        ]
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
      throw Self.transcriptUnavailable
    }
    switch result {
    case let .output(page):
      return ["contents": .array(Self.contents(page, uri: uri, address: address))]
    case let .failed(said) where said.word == LedgerFailure.notFound(address.id).word:
      throw ResourceRefusal(code: -32002, message: "No such transcript")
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
    case .refused, .unreachable:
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

  private static let transcriptUnavailable = ResourceRefusal(
    code: -32603,
    message: "Transcript unavailable",
  )

  private static func uri(_ id: DispatchID, _ stream: WorkerStream) -> String {
    "cowork://dispatch/" + id.value + "/" + stream.rawValue
  }

  private static func contents(
    _ page: OutputPage,
    uri: String,
    address: TranscriptAddress,
  ) -> [JSON] {
    let whole = page.droppedBytes == 0 && page.nextOffset == nil && page.sealed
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
