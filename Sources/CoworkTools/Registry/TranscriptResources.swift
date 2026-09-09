import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTransport
import Foundation

actor TranscriptResources: ResourceServing {
  nonisolated var templates: JSON {
    Self.templates
  }

  let daemon: any DaemonCalling
  let session: String
  let cursors = ReadCursors()

  init(daemon: any DaemonCalling, session: String) {
    self.daemon = daemon
    self.session = session
  }

  static var templates: JSON {
    ["resourceTemplates": [[
      "uriTemplate": "cowork://dispatch/{id}/{channel}",
      "name": "dispatch-transcript",
      "description": "Retained stdout or stderr; read the header before the payload.",
      "mimeType": "text/plain; charset=utf-8",
    ]]]
  }

  func list(_ params: JSON, id: RPCID) async -> JSON {
    do {
      var cursor: ReadCursor?
      if let value = params.object?["cursor"] {
        guard let key = value.string else { return invalid(id) }
        cursor = try await cursors.read(key, tool: "resources", fingerprint: .string(session))
      }
      let result = try await daemon.call(.list(
        request: UUID().uuidString,
        filter: LedgerFilter(session: session),
        token: cursor?.token,
        offset: cursor?.offset,
        limit: 25,
      ))
      guard case let .listed(token, records, offset, refusals) = result, refusals.isEmpty
      else { return RPCReply.error(-32603, "Transcript inventory unavailable", id: id.json) }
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
          return RPCReply.error(-32603, "Transcript inventory did not advance", id: id.json)
        }
        fields["nextCursor"] = await .string(cursors.retain(ReadCursor(
          tool: "resources",
          fingerprint: .string(session),
          token: token,
          offset: offset,
        )))
      }
      return RPCReply.result(.object(fields), id: id.json)
    } catch is ToolFailure { return invalid(id) } catch { return RPCReply.error(
      -32603,
      "Transcript inventory unavailable",
      id: id.json,
    ) }
  }

  func read(_ params: JSON, id: RPCID) async -> JSON {
    guard let uri = params["uri"].string,
          let address = TranscriptAddress(uri) else { return invalid(id) }
    do {
      let result = try await daemon.call(.output(
        request: UUID().uuidString,
        id: address.id,
        stream: address.stream == .stdout ? .stdout : .stderr,
        offset: nil,
        limit: 65536,
      ))
      switch result {
      case let .output(page):
        return RPCReply.result(
          ["contents": .array(Self.contents(page, uri: uri, address: address))],
          id: id.json,
        )
      case .refused(.notFound):
        return RPCReply.error(-32002, "No such transcript", id: id.json)
      default: return RPCReply.error(-32603, "Transcript unavailable", id: id.json)
      }
    } catch { return RPCReply.error(-32603, "Transcript unavailable", id: id.json) }
  }

  private func invalid(_ id: RPCID) -> JSON {
    RPCReply.error(-32602, "Invalid transcript URI or resource cursor", id: id.json)
  }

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
