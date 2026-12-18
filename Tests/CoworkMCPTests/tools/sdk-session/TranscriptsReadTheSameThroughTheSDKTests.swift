import CoworkDaemon
import CoworkRecords
import CoworkToolKit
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
  func `the template list is the same through either server`() async throws {
    let (old, new) = await Self.servers()

    let before = await old.request("resources/templates/list")
    let after = await new.request("resources/templates/list")

    #expect(try #require(before["result"]["resourceTemplates"].array).count == 1)
    // The SDK session's template adds one sentence: its {id} may be a task id
    // (every-parent-tool-accepts-a-task-id). Everything else is the same.
    #expect(Self.withoutTaskIDNote(after["result"]["resourceTemplates"])
      == before["result"]["resourceTemplates"])
    #expect(after["result"]["resourceTemplates"] != before["result"]["resourceTemplates"])
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-template

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing
  @Test
  func `a listing names this session's transcripts the same way, 25 dispatches a page`() async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.setResult(Self.listed(nextOffset: nil))
    }
    let before = await old.request("resources/list")
    let after = await new.request("resources/list")

    #expect(before["result"]["resources"].array?.count == 2)
    #expect(after["result"]["resources"] == before["result"]["resources"])
    #expect(after["result"]["nextCursor"] == .null)
    #expect(before["result"]["nextCursor"] == .null)
    #expect(await Self.listings(of: new) == [Self.firstPage])
    #expect(await Self.listings(of: new) == Self.listings(of: old))
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-paging
  @Test
  func `each server's own cursor turns the page, and a forged one is refused`() async throws {
    let (old, new) = await Self.servers()

    var stalled: [JSON] = []
    for rig in [old, new] {
      await rig.daemon.setResult(Self.listed(nextOffset: 25))
      let first = await rig.request("resources/list")
      let cursor = try #require(first["result"]["nextCursor"].string)
      #expect(cursor.hasPrefix("cw1_"))
      // The daemon answers the second page with the same offset again.
      let second = await rig.request("resources/list", params: ["cursor": .string(cursor)])
      stalled.append(Self.refusal(second))
    }
    let before = await old.request("resources/list", params: ["cursor": "forged"])
    let after = await new.request("resources/list", params: ["cursor": "forged"])

    #expect(await Self.listings(of: new) == [Self.firstPage, Self.secondPage])
    #expect(await Self.listings(of: new) == Self.listings(of: old))
    #expect(before["error"]["code"] == -32602)
    #expect(Self.refusal(after) == Self.refusal(before))
    #expect(stalled[0]["code"] == -32603)
    #expect(stalled[1] == stalled[0])
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-paging

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing-fault
  @Test
  func `a listing the daemon cannot answer is refused the same way`() async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.setResult(.malformed("daemon fault"))
    }
    let before = await old.request("resources/list")
    let after = await new.request("resources/list")

    #expect(before["error"]["code"] == -32603)
    #expect(Self.refusal(after) == Self.refusal(before))
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-listing-fault

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.malformed-params
  /// The SDK reads these members before cowork does, so the words are its
  /// own; the code, and the daemon never being asked, are the same.
  @Test(arguments: Self.malformedParams)
  func `a request whose members are the wrong shape is refused with the same code`(
    method: String,
    params: JSON,
  ) async {
    let (old, new) = await Self.servers()

    let before = await old.request(method, params: params)
    let after = await new.request(method, params: params)

    #expect(before["error"]["code"] == -32602)
    #expect(after["error"]["code"] == before["error"]["code"])
    #expect(await new.daemon.recordedAsks.isEmpty)
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.malformed-params

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-bytes
  @Test(arguments: Self.pages)
  func `a transcript reads as the same header and payload through either server`(
    page: OutputPage,
  ) async throws {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.setResult(.output(page))
    }
    let before = await old.request("resources/read", params: ["uri": .string(Self.uri)])
    let after = await new.request("resources/read", params: ["uri": .string(Self.uri)])

    #expect(try #require(before["result"]["contents"].array).count == 2)
    #expect(after["result"]["contents"] == before["result"]["contents"])
    #expect(await Self.reads(of: new) == [Self.headRead])
    #expect(await Self.reads(of: new) == Self.reads(of: old))
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-bytes

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-refused-address
  @Test(arguments: Self.refusedAddresses)
  func `an address that is not a transcript is refused the same way and asks the daemon nothing`(
    uri: String,
  ) async {
    let (old, new) = await Self.servers()

    let before = await old.request("resources/read", params: ["uri": .string(uri)])
    let after = await new.request("resources/read", params: ["uri": .string(uri)])

    #expect(before["error"]["code"] == -32602)
    #expect(Self.refusal(after) == Self.refusal(before))
    #expect(await new.daemon.recordedAsks.isEmpty)
    #expect(await old.daemon.recordedAsks.isEmpty)
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-refused-address

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-missing
  @Test(arguments: [
    RegistryResult.refused(.notFound(ToolsRig.record.id)),
    RegistryResult.malformed("daemon fault"),
  ])
  func `a missing or unreadable transcript is refused with the same code and words`(
    result: RegistryResult,
  ) async {
    let (old, new) = await Self.servers()

    for rig in [old, new] {
      await rig.daemon.setResult(result)
    }
    let before = await old.request("resources/read", params: ["uri": .string(Self.uri)])
    let after = await new.request("resources/read", params: ["uri": .string(Self.uri)])

    #expect(before["error"]["code"].integer != nil)
    #expect(Self.refusal(after) == Self.refusal(before))
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.same-missing

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.no-subscriptions
  @Test
  func `resources are advertised without subscriptions, and a subscribe is refused`() async {
    let (old, new) = await Self.servers()

    let discovered = await new.request("server/discover")
    let before = await old.request("resources/subscribe", params: ["uri": .string(Self.uri)])
    let after = await new.request("resources/subscribe", params: ["uri": .string(Self.uri)])

    let resources = discovered["result"]["capabilities"]["resources"]
    #expect(resources.object != nil)
    #expect(resources["subscribe"] != true)
    #expect(resources["listChanged"] != true)
    #expect(before["error"]["code"] == -32601)
    #expect(after["error"]["code"] == before["error"]["code"])
    await old.close()
    await new.close()
  }

  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.no-subscriptions

  // @use-case:tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.listen-honours-nothing
  @Test
  func `a subscription stream naming a transcript is acknowledged with nothing honoured`() async {
    let new = ToolsRig(throughSDK: true)

    await new.send([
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

    #expect(await eventually { Self.acknowledgement(in: new) != nil })
    #expect(Self.acknowledgement(in: new)?["notifications"].object?.isEmpty == true)
    #expect(await new.daemon.recordedAsks.isEmpty)
    await new.close()
  }
  // @use-case:end tools.sdk-session.transcripts-read-the-same-through-the-sdk#unit-tests.listen-honours-nothing
}

private extension TranscriptsReadTheSameThroughTheSDKTests {
  static let taskIDNote =
    " {id} is a dispatch id, or a task id standing for the dispatch its task watches."

  static func withoutTaskIDNote(_ templates: JSON) -> JSON {
    guard let list = templates.array else { return templates }
    return .array(list.map { template in
      guard var fields = template.object, let said = fields["description"]?.string,
            said.hasSuffix(taskIDNote) else { return template }
      fields["description"] = .string(String(said.dropLast(taskIDNote.count)))
      return .object(fields)
    })
  }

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

  /// Both servers, each ready for its first request.
  static func servers() async -> (ToolsRig, ToolsRig) {
    let old = ToolsRig()
    _ = await old.initialize()
    return (old, ToolsRig(throughSDK: true))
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
      guard case let .output(_, id, stream, offset, limit) = ask else { return nil }
      return Read(id: id.value, stream: stream.rawValue, offset: offset, limit: limit)
    }
  }
}
