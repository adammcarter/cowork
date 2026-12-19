import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.listing.cursors-transfer-with-exact-query", .timeLimit(.minutes(1)))
struct CursorsTransferWithExactQueryTests {
  // @use-case:tools.listing.cursors-transfer-with-exact-query#unit-tests.reconnect-and-changed-query
  @Test func `reconnect and changed query`() async throws {
    let rig = try await WriteToolsRig.open()
    for seed in 1 ... 3 {
      try await rig.stage.records.create(RecordStage.record(RecordStage.mint(seed: UInt64(seed))))
    }
    let firstTool = try #require(readTools(daemon: rig.client, session: "s_1")
      .first { $0.name == "dispatch_list" })
    let first = await firstTool.call(arguments: ["scope": "global", "max_rows": 1])
    let cursor: String = try #require(first.value["structuredContent"]["cursor"].string)
    let pair = SocketPair()
    let successor = daemonClient(over: DescriptorChannel(descriptor: pair.theirs))
    await rig.rig.acceptor.hand(SocketSession(
      over: DescriptorChannel(descriptor: pair.mine),
      clock: ManualClock(),
    ))
    _ = try await successor.attach(rig.stage.hello())
    let nextTool = try #require(readTools(daemon: successor, session: "different")
      .first { $0.name == "dispatch_list" })
    let next = await nextTool.call(arguments: [
      "scope": "global",
      "max_rows": 1,
      "cursor": .string(cursor),
    ])
    #expect(next.value["isError"] == false)
    #expect(next.value["structuredContent"]["dispatches"][0]["id"].string == RecordStage
      .mint(seed: 2)
      .value)
    for args: JSON in [
      ["scope": "session", "cursor": .string(cursor)],
      ["scope": "global", "tag": "changed", "cursor": .string(cursor)],
      ["scope": "global", "cursor": "garbage"],
      ["scope": "global", "cursor": .string(cursor + "x")],
    ] {
      #expect(await nextTool.call(arguments: args).value["isError"] == true)
    }
    await successor.close()
    pair.theyHangUp()
    await rig.close()
  }
  // @use-case:end tools.listing.cursors-transfer-with-exact-query#unit-tests.reconnect-and-changed-query
}
