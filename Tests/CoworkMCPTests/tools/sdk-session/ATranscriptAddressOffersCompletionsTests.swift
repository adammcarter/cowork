import CoworkContract
import CoworkFailures
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite(
  "tools.sdk-session.a-transcript-address-offers-completions",
  .timeLimit(.minutes(1)),
)
struct ATranscriptAddressOffersCompletionsTests {
  // @use-case:tools.sdk-session.a-transcript-address-offers-completions#unit-tests.channel
  @Test(arguments: Self.channels)
  func `the channel completes to the streams it starts, asking the daemon nothing`(
    typed: String,
    values: [String],
  ) async {
    let rig = ToolsRig()

    let discovered = await rig.request("server/discover")
    let reply = await rig.request("completion/complete", params: Self.params("channel", typed))

    #expect(discovered["result"]["capabilities"]["completions"].object != nil)
    #expect(reply["result"]["completion"] == Self.whole(values))
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#unit-tests.channel

  // @use-case:tools.sdk-session.a-transcript-address-offers-completions#unit-tests.dispatch-ids
  @Test(arguments: Self.dispatchIDs)
  func `the id completes to this session's dispatches it starts, from one page of 100`(
    typed: String,
    values: [String],
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(Self.listed(nextOffset: nil, refusals: []))

    let reply = await rig.request("completion/complete", params: Self.params("id", typed))

    #expect(reply["result"]["completion"] == Self.whole(values))
    #expect(await Self.listings(of: rig) == [Self.onePage])
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#unit-tests.dispatch-ids

  // @use-case:tools.sdk-session.a-transcript-address-offers-completions#unit-tests.cut-listing
  @Test(arguments: [
    (Self.listed(nextOffset: 25, refusals: []), "d_0", [Self.first, Self.second]),
    (
      Self.listed(nextOffset: nil, refusals: [SessionFailure.unexpectedAnswer.said]),
      "d_0",
      [Self.first, Self.second],
    ),
    (Self.overfull, "d_2", Array(Self.overfullIDs.prefix(100))),
  ])
  func `a page that is not the whole listing says more are available and gives no total`(
    result: RegistryResult,
    typed: String,
    values: [String],
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(result)

    let reply = await rig.request("completion/complete", params: Self.params("id", typed))

    #expect(reply["result"]["completion"] == Self.cut(values))
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#unit-tests.cut-listing

  // @use-case:tools.sdk-session.a-transcript-address-offers-completions#unit-tests.nothing-to-offer
  @Test(arguments: Self.elsewhere)
  func `anything but the transcript template's two arguments answers an empty list`(
    reference: JSON,
    argument: String,
  ) async throws {
    let rig = ToolsRig()

    let reply = await rig.request("completion/complete", params: [
      "ref": reference,
      "argument": ["name": .string(argument), "value": .string(Self.typedText)],
    ])

    #expect(reply["error"] == .null)
    #expect(reply["result"]["completion"] == Self.whole([]))
    #expect(try !String(decoding: reply.bytes(), as: UTF8.self).contains(Self.typedText))
    #expect(await rig.daemon.recordedAsks.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#unit-tests.nothing-to-offer

  // @use-case:tools.sdk-session.a-transcript-address-offers-completions#unit-tests.daemon-cannot-answer
  @Test(arguments: [
    RegistryResult.failed(SessionFailure.unexpectedAnswer.said),
    .retired,
  ])
  func `a daemon that cannot list answers an empty list, not an error`(
    result: RegistryResult,
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(result)

    let reply = await rig.request("completion/complete", params: Self.params("id", ""))

    #expect(reply["error"] == .null)
    #expect(reply["result"]["completion"] == Self.whole([]))
    await rig.close()
  }
  // @use-case:end tools.sdk-session.a-transcript-address-offers-completions#unit-tests.daemon-cannot-answer
}

private extension ATranscriptAddressOffersCompletionsTests {
  static let template = "cowork://dispatch/{id}/{channel}"
  /// Client text, which a reply must never carry back.
  static let typedText = "typed-by-the-client"

  // The daemon's order, deliberately not sorted.
  static let first = "d_0000000000000000000000000B"
  static let middle = "d_1000000000000000000000000C"
  static let second = "d_0000000000000000000000000A"

  static let channels: [(String, [String])] = [
    ("", ["stdout", "stderr"]),
    ("std", ["stdout", "stderr"]),
    ("stde", ["stderr"]),
    ("stdout", ["stdout"]),
    ("STD", []),
    ("stdin", []),
  ]

  static let dispatchIDs: [(String, [String])] = [
    ("", [first, middle, second]),
    ("d_0", [first, second]),
    ("d_1", [middle]),
    ("D_0", []),
    (second, [second]),
  ]

  static let elsewhere: [(JSON, String)] = [
    (["type": "ref/resource", "uri": "file:///{path}"], "id"),
    (["type": "ref/resource", "uri": "cowork://dispatch/{id}"], "id"),
    (["type": "ref/prompt", "name": "dispatch"], "id"),
    (["type": "ref/elsewhere", "uri": .string(template)], "id"),
    (["type": "ref/resource", "uri": .string(template)], "stream"),
  ]

  static let onePage = Listing(session: session, token: nil, offset: nil, limit: 100)

  static var session: String {
    ToolsRig.hello.origin.session
  }

  struct Listing: Equatable {
    let session: String?
    let token: String?
    let offset: Int?
    let limit: Int
  }

  static func params(_ argument: String, _ typed: String) -> JSON {
    [
      "ref": ["type": "ref/resource", "uri": .string(template)],
      "argument": ["name": .string(argument), "value": .string(typed)],
    ]
  }

  /// A completion that is every match there is. The SDK writes `hasMore`
  /// only when it is true.
  static func whole(_ values: [String]) -> JSON {
    ["values": .array(values.map(JSON.string)), "total": .integer(Int64(values.count))]
  }

  /// A completion cut short: more may match than were seen.
  static func cut(_ values: [String]) -> JSON {
    ["values": .array(values.map(JSON.string)), "hasMore": true]
  }

  static func listed(nextOffset: Int?, refusals: [SaidFailure]) -> RegistryResult {
    .listed(
      token: "snap",
      records: [first, middle, second].map(record),
      nextOffset: nextOffset,
      refusals: refusals,
    )
  }

  /// More ids than one completion may carry, on a page that says it is whole.
  static let overfullIDs = (0 ..< 101).map {
    "d_2" + String(repeating: "0", count: 21) + String(1000 + $0)
  }

  static var overfull: RegistryResult {
    .listed(token: "snap", records: overfullIDs.map(record), nextOffset: nil, refusals: [])
  }

  static func record(_ id: String) -> Record {
    Record(
      id: DispatchID(id) ?? ToolsRig.record.id,
      backend: "backend",
      intent: "Complete testing",
      origin: ToolsRig.hello.origin,
      startedAt: Date(timeIntervalSince1970: 0),
      pid: 4242,
    )
  }

  static func listings(of rig: ToolsRig) async -> [Listing] {
    await rig.daemon.recordedAsks.compactMap { ask in
      guard case let .list(_, filter, token, offset, limit) = ask else { return nil }
      return Listing(session: filter.session, token: token, offset: offset, limit: limit)
    }
  }
}
