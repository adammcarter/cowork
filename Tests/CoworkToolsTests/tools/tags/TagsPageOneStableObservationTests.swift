import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.tags.tags-page-one-stable-observation")
struct TagsPageOneStableObservationTests {
  // @use-case:tools.tags.tags-page-one-stable-observation#unit-tests.pages-one-observation
  @Test func `pages one observation`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(.tags(
      [LedgerTag(value: "Alpha", workers: 2), LedgerTag(value: "É", workers: 1)],
      refusals: [],
    ))
    let first = await rig.call("dispatch_tags", arguments: ["scope": "global", "max_rows": 1])
    #expect(first["result"]["structuredContent"]["tags"][0]["tag"] == "Alpha")
    #expect(first["result"]["structuredContent"]["tags"][0]["workers"] == 2)
    #expect(first["result"]["structuredContent"]["tags"][0]["tag-display"] ==
      "\u{2068}Alpha\u{2069}")
    let cursor = try #require(first["result"]["structuredContent"]["cursor"].string)
    let last = await rig.call(
      "dispatch_tags",
      arguments: ["scope": "global", "max_rows": 1, "cursor": .string(cursor)],
    )
    #expect(last["result"]["structuredContent"]["tags"][0]["tag"] == "É")
    #expect(last["result"]["structuredContent"]["cursor"] == nil)
    #expect(await rig.daemon.askNames == ["tags"])
    await rig.close()
  }

  // @use-case:end tools.tags.tags-page-one-stable-observation#unit-tests.pages-one-observation

  // @use-case:tools.tags.tags-page-one-stable-observation#unit-tests.bad-page-size
  @Test(arguments: [JSON.integer(0), JSON.integer(-1), JSON.number(1.2), JSON.bool(true)])
  func `bad page size`(size: JSON) async {
    let rig = ToolsRig()
    #expect(await rig.call("dispatch_tags", arguments: [
      "scope": "global",
      "max_rows": size,
    ])["result"]["isError"] == true)
    await rig.close()
  }
  // @use-case:end tools.tags.tags-page-one-stable-observation#unit-tests.bad-page-size
}
