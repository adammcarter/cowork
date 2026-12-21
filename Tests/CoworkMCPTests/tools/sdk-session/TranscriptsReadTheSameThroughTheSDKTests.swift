import CoworkContract
import CoworkFailures
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.transcripts-read-the-same-through-the-sdk",
  .timeLimit(.minutes(1)),
)
struct TranscriptsReadTheSameThroughTheSDKTests {
  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-template
  @Test
  func `the template list names the one transcript template`() async {
    let rig = ToolsRig()

    let reply = await rig.request("resources/templates/list")

    #expect(reply["result"]["resourceTemplates"] == Self.templates)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-template

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing
  @Test
  func `a listing names this session's transcripts, 25 dispatches a page`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(Self.listed(nextOffset: nil))

    let reply = await rig.request("resources/list")

    #expect(reply["result"]["resources"] == Self.resources)
    #expect(reply["result"]["nextCursor"] == .null)
    #expect(await Self.listings(of: rig) == [Self.firstPage])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-paging
  @Test
  func `the session's own cursor turns the page, and a forged one is refused`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(Self.listed(nextOffset: 25))

    let first = await rig.request("resources/list")
    let cursor = try #require(first["result"]["nextCursor"].string)
    // The daemon answers the second page with the same offset again.
    let stalled = await rig.request("resources/list", params: ["cursor": .string(cursor)])
    let forged = await rig.request("resources/list", params: ["cursor": "forged"])

    #expect(cursor.hasPrefix("cw1_"))
    #expect(await Self.listings(of: rig) == [Self.firstPage, Self.secondPage])
    #expect(Self.refusal(forged) == Self.forgedCursor)
    #expect(Self.refusal(stalled) == Self.stalledCursor)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-paging

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing-fault
  @Test
  func `a listing the daemon cannot answer is refused as a fault`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.failed(SessionFailure.unexpectedAnswer.said))

    let reply = await rig.request("resources/list")

    #expect(Self.refusal(reply) == Self.listingFault)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing-fault

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.malformed-params
  /// The SDK reads these members before cowork does, so the words are its
  /// own; the code, and the daemon never being asked, are the same.
  @Test(arguments: Self.malformedParams)
  func `a request whose members are the wrong shape is refused as invalid`(
    method: String,
    params: JSON,
  ) async {
    let rig = ToolsRig()

    let reply = await rig.request(method, params: params)

    #expect(reply["error"]["code"] == -32602)
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.malformed-params

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-bytes
  @Test(arguments: zip(Self.pages, Self.contents))
  func `a transcript reads as its header and payload`(
    page: OutputPage,
    contents: JSON,
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.output(page))

    let reply = await rig.request("resources/read", params: ["uri": .string(Self.uri)])

    #expect(reply["result"]["contents"] == contents)
    #expect(await Self.reads(of: rig) == [Self.headRead])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-bytes

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-refused-address
  @Test(arguments: Self.refusedAddresses)
  func `an address that is not a transcript is refused and asks the daemon nothing`(
    uri: String,
  ) async {
    let rig = ToolsRig()

    let reply = await rig.request("resources/read", params: ["uri": .string(uri)])

    #expect(Self.refusal(reply) == Self.notATranscript)
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-refused-address

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-missing
  @Test(arguments: zip(
    [
      RegistryResult.failed(LedgerFailure.notFound(ToolsRig.record.id).said),
      .retired,
    ],
    Self.missing,
  ))
  func `a missing or unreadable transcript is refused with its code and words`(
    result: RegistryResult,
    refusal: JSON,
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(result)

    let reply = await rig.request("resources/read", params: ["uri": .string(Self.uri)])

    #expect(Self.refusal(reply) == refusal)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-missing

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.list-changes-without-subscriptions
  @Test
  func `resources advertise list changes and subscriptions, and a subscribe is refused`(
  ) async {
    let rig = ToolsRig()

    let discovered = await rig.request("server/discover")
    let subscribed = await rig.request("resources/subscribe", params: ["uri": .string(Self.uri)])

    let resources = discovered["result"]["capabilities"]["resources"]
    #expect(resources.object != nil)
    #expect(resources["subscribe"] == true)
    #expect(resources["listChanged"] == true)
    #expect(subscribed["error"]["code"] == -32601)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.list-changes-without-subscriptions

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.listen-honours-list-changes
  @Test
  func `a subscription stream naming a transcript is acknowledged honouring it and list changes`(
  ) async {
    let rig = ToolsRig()

    await rig.send([
      "jsonrpc": "2.0",
      "id": "listen",
      "method": "subscriptions/listen",
      "params": [
        "notifications": [
          "resourceSubscriptions": [.string(Self.uri)],
          "resourcesListChanged": true,
        ],
        "_meta": .object(ToolsRig.statelessMeta),
      ],
    ])

    #expect(await rig.channel.until { _ in Self.acknowledgement(in: rig) != nil })
    #expect(Self.acknowledgement(in: rig)?["notifications"] == [
      "resourceSubscriptions": [.string(Self.uri)],
      "resourcesListChanged": true,
    ])
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.listen-honours-list-changes
}

private extension TranscriptsReadTheSameThroughTheSDKTests {
  /// The header's last line when a transcript reads on past what was served.
  static let next = "\nnext: {\"arguments\":{\"id\":\"d_00000000000000000000000001\","
    + "\"max_bytes\":65536,\"source\":\"stdout\",\"view\":\"bytes\"},"
    + "\"tool\":\"dispatch_output\"}"
  // The answers below are pinned as the SDK session gives them.

  static let templates: JSON = [
    [
      "description": .string(
        "Retained stdout or stderr; read the header before the payload. "
          + "{id} is a dispatch id, or a task id standing for the dispatch its task watches.",
      ),
      "mimeType": "text/plain; charset=utf-8",
      "name": "dispatch-transcript",
      "uriTemplate": "cowork://dispatch/{id}/{channel}",
    ],
  ]
  static let resources: JSON = [
    [
      "description": .string("Standard output of dispatch d_00000000000000000000000001, "
        + "as cowork keeps it; read the header before the payload."),
      "mimeType": "text/plain; charset=utf-8",
      "name": "d_00000000000000000000000001/stdout",
      "title": "\u{2068}Read testing\u{2069} · stdout",
      "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
    ],
    [
      "description": .string("Standard error of dispatch d_00000000000000000000000001, "
        + "as cowork keeps it; read the header before the payload."),
      "mimeType": "text/plain; charset=utf-8",
      "name": "d_00000000000000000000000001/stderr",
      "title": "\u{2068}Read testing\u{2069} · stderr",
      "uri": "cowork://dispatch/d_00000000000000000000000001/stderr",
    ],
  ]
  static let forgedCursor: JSON = [
    "code": -32602,
    "message": "Invalid transcript URI or resource cursor",
  ]
  static let stalledCursor: JSON = [
    "code": -32603,
    "message": "Transcript inventory did not advance",
  ]
  static let listingFault: JSON = [
    "code": -32603,
    "message": "Transcript inventory unavailable",
  ]
  static let notATranscript: JSON = [
    "code": -32602,
    "message": "Invalid transcript URI or resource cursor",
  ]
  static let missing: [JSON] = [
    [
      "code": -32002,
      "message": "No such transcript",
    ],
    [
      "code": -32603,
      "message": "Transcript unavailable",
    ],
  ]
  /// Each of `pages` as a read serves it: its header, then its payload.
  static let contents: [JSON] = [
    [
      [
        "_meta": [
          "cowork.dev/part": "header",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": .string("state: available\nwhole: false\nsealed: true\n"
          + "offset: 3\ndropped-bytes: 3\nbytes: 9\nserved-from: head" + Self.next),
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
      [
        "_meta": [
          "cowork.dev/part": "payload",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": "hello\n雪",
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
    ],
    [
      [
        "_meta": [
          "cowork.dev/part": "header",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": .string("state: available\nwhole: true\nsealed: true\n"
          + "offset: 0\ndropped-bytes: 0\nbytes: 3\nserved-from: head"),
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
      [
        "_meta": [
          "cowork.dev/part": "payload",
        ],
        "blob": "AP8B",
        "mimeType": "application/octet-stream",
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
    ],
    [
      [
        "_meta": [
          "cowork.dev/part": "header",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": .string("state: available\nwhole: true\nsealed: true\n"
          + "offset: 0\ndropped-bytes: 0\nbytes: 0\nserved-from: head"),
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
      [
        "_meta": [
          "cowork.dev/part": "payload",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": "",
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
    ],
    [
      [
        "_meta": [
          "cowork.dev/part": "header",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": .string("state: available\nwhole: false\nsealed: false\n"
          + "offset: 0\ndropped-bytes: 0\nbytes: 22\nserved-from: head" + Self.next),
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
      [
        "_meta": [
          "cowork.dev/part": "payload",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": "\u{1B}[31mred\u{0}\u{2028}\u{202E}gnp.exe",
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
    ],
    [
      [
        "_meta": [
          "cowork.dev/part": "header",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": .string("state: available\nwhole: false\nsealed: true\n"
          + "offset: 0\ndropped-bytes: 0\nbytes: 3\nserved-from: head" + Self.next),
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
      [
        "_meta": [
          "cowork.dev/part": "payload",
        ],
        "mimeType": "text/plain; charset=utf-8",
        "text": "cut",
        "uri": "cowork://dispatch/d_00000000000000000000000001/stdout",
      ],
    ],
  ]

  static let uri = "cowork://dispatch/" + ToolsRig.id + "/stdout"

  /// Retained bytes as they reach a reader: whole or cut, text or not, and
  /// text a terminal or a model could be fooled by.
  static let pages: [OutputPage] = [
    page(Data("hello\n雪".utf8), dropped: 3, sealed: true),
    page(Data([0, 255, 1]), dropped: 0, sealed: true),
    page(Data(), dropped: 0, sealed: true),
    page(Data("\u{1B}[31mred\u{0}\u{2028}\u{202E}gnp.exe".utf8), dropped: 0, sealed: false),
    page(Data("cut".utf8), dropped: 0, sealed: true, nextOffset: 65536),
  ]

  static let refusedAddresses = [
    "file:///secret",
    "cowork://dispatch/not-a-dispatch/stdout",
    "cowork://dispatch/" + ToolsRig.id + "/stdin",
    "cowork://dispatch/" + ToolsRig.id + "/stdout/more",
    "cowork://dispatch/" + ToolsRig.id + "%2Fstdout",
    "cowork://dispatch/../" + ToolsRig.id + "/stdout",
  ]

  static let malformedParams: [(String, JSON)] = [
    ("resources/read", [:]),
    ("resources/read", ["uri": 42]),
    ("resources/list", ["cursor": 42]),
  ]

  static let firstPage = Listing(session: session, token: nil, offset: nil, limit: 25)
  static let secondPage = Listing(session: session, token: "snap", offset: 25, limit: 25)
  static let headRead = Read(id: ToolsRig.id, stream: "stdout", offset: nil, limit: 65536)

  static var session: String {
    ToolsRig.hello.origin.session
  }

  struct Listing: Equatable {
    let session: String?
    let token: String?
    let offset: Int?
    let limit: Int
  }

  struct Read: Equatable {
    let id: String
    let stream: String
    let offset: Int?
    let limit: Int
  }

  static func page(
    _ bytes: Data,
    dropped: Int,
    sealed: Bool,
    nextOffset: Int? = nil,
  ) -> OutputPage {
    OutputPage(
      bytes: bytes,
      offset: dropped,
      nextOffset: nextOffset,
      droppedBytes: dropped,
      sealed: sealed,
    )
  }

  static func listed(nextOffset: Int?) -> RegistryResult {
    .listed(token: "snap", records: [ToolsRig.record], nextOffset: nextOffset, refusals: [])
  }

  /// What a caller reads from a refusal.
  static func refusal(_ response: JSON) -> JSON {
    ["code": response["error"]["code"], "message": response["error"]["message"]]
  }

  static func acknowledgement(in rig: ToolsRig) -> JSON? {
    rig.messages.first { $0["method"] == "notifications/subscriptions/acknowledged" }?["params"]
  }

  static func listings(of rig: ToolsRig) async -> [Listing] {
    await rig.daemon.recordedAsks.compactMap { ask in
      guard case let .list(_, filter, token, offset, limit) = ask else { return nil }
      return Listing(session: filter.session, token: token, offset: offset, limit: limit)
    }
  }

  static func reads(of rig: ToolsRig) async -> [Read] {
    await rig.daemon.recordedAsks.compactMap { ask in
      guard case let .output(_, id, stream, offset, limit, _) = ask else { return nil }
      return Read(id: id.value, stream: stream.rawValue, offset: offset, limit: limit)
    }
  }
}
