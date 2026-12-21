import CoworkContract
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.sdk-session.results-say-how-long-they-may-be-reused", .timeLimit(.minutes(1)))
struct ResultsSayHowLongTheyMayBeReusedTests {
  // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.constant-for-the-session
  @Test(arguments: ["tools/list", "resources/templates/list", "server/discover"])
  func `what cannot change for a session may be reused for an hour by this client`(
    method: String,
  ) async {
    let rig = ToolsRig()

    let reply = await rig.request(method)

    #expect(Self.hint(reply) == Self.anHour)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.constant-for-the-session

  // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.sealed-transcript
  @Test
  func `a sealed transcript read whole may be reused for an hour by this client`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.output(Self.page(sealed: true)))

    let reply = await rig.request("resources/read", params: ["uri": .string(Self.uri)])

    #expect(Self.hint(reply) == Self.anHour)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.sealed-transcript

  // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.listing-is-stale-at-once
  @Test
  func `a transcript listing is stale at once`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(
      .listed(token: "snap", records: [ToolsRig.record], nextOffset: nil, refusals: []),
    )

    let reply = await rig.request("resources/list")

    #expect(reply["result"]["resources"].array?.isEmpty == false)
    #expect(Self.hint(reply) == Self.staleAtOnce)
    await rig.close()
  }

  // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.listing-is-stale-at-once

  // @use-case:tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.partial-transcript-is-stale-at-once
  @Test(arguments: [
    Self.page(sealed: false),
    Self.page(sealed: true, dropped: 3),
    Self.page(sealed: true, nextOffset: 65536),
  ])
  func `a transcript still being written, cut short or read in part is stale at once`(
    page: OutputPage,
  ) async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.output(page))

    let reply = await rig.request("resources/read", params: ["uri": .string(Self.uri)])

    #expect(reply["result"]["contents"].array?.count == 2)
    #expect(Self.hint(reply) == Self.staleAtOnce)
    await rig.close()
  }
  // @use-case:end tools.sdk-session.results-say-how-long-they-may-be-reused#unit-tests.partial-transcript-is-stale-at-once
}

private extension ResultsSayHowLongTheyMayBeReusedTests {
  static let uri = "cowork://dispatch/" + ToolsRig.id + "/stdout"
  static let anHour: JSON = ["ttlMs": 3_600_000, "cacheScope": "private"]
  static let staleAtOnce: JSON = ["ttlMs": 0, "cacheScope": "private"]

  /// The cache hint a result carries.
  static func hint(_ reply: JSON) -> JSON {
    ["ttlMs": reply["result"]["ttlMs"], "cacheScope": reply["result"]["cacheScope"]]
  }

  static func page(sealed: Bool, dropped: Int = 0, nextOffset: Int? = nil) -> OutputPage {
    OutputPage(
      bytes: Data("done\n".utf8),
      offset: dropped,
      nextOffset: nextOffset,
      droppedBytes: dropped,
      sealed: sealed,
    )
  }
}
