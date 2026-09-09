import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.listing.cursors_remain_bound_to_snapshot_and_session
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.listing.cursors_remain_bound_to_snapshot_and_session")
struct CursorsRemainBoundToSnapshotAndSessionTests {
  @Test func `opaque continuation and binding`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "private-daemon-token",
      records: [ToolsRig.record],
      nextOffset: 1,
      refusals: [],
    ))
    let first = await rig.call("dispatch_list", arguments: ["scope": "global", "max_rows": 1])
    let cursor = try #require(first["result"]["structuredContent"]["cursor"].string)
    #expect(!cursor.contains("private-daemon-token"))
    _ = await rig.call(
      "dispatch_list",
      arguments: ["scope": "global", "cursor": .string(cursor), "max_rows": 2],
    )
    #expect(await rig.daemon.offsets == [nil, 1])
    for args: JSON in [
      ["scope": "session", "cursor": .string(cursor)],
      ["scope": "global", "cursor": .string(cursor), "tag": "different"],
      ["scope": "global", "cursor": "garbage"],
    ] {
      #expect(await rig.call("dispatch_list", arguments: args)["result"]["isError"] == true)
    }
    #expect(await rig.call(
      "dispatch_tags",
      arguments: ["scope": "global", "cursor": .string(cursor)],
    )["result"]["isError"] == true)
    let other = ToolsRig()
    #expect(await other.call(
      "dispatch_list",
      arguments: ["scope": "global", "cursor": .string(cursor)],
    )["result"]["isError"] == true)
    await other.close()
    await rig.close()
  }

  @Test(.soak) func `retention expires oldest and keeps exact unicode filter`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "snapshot",
      records: [ToolsRig.record],
      nextOffset: 1,
      refusals: [],
    ))
    let first = await rig.call("dispatch_list", arguments: ["scope": "global", "tag": "é"])
    let cursor = try #require(first["result"]["structuredContent"]["cursor"].string)
    #expect(await rig.call(
      "dispatch_list",
      arguments: ["scope": "global", "tag": "é", "cursor": .string(cursor)],
    )["result"]["isError"] == true)
    for _ in 0 ..< 128 {
      _ = await rig.call("dispatch_list", arguments: ["scope": "global"])
    }
    #expect(await rig.call(
      "dispatch_list",
      arguments: ["scope": "global", "tag": "é", "cursor": .string(cursor)],
    )["result"]["isError"] == true)
    await rig.close()
  }

  @Test func `changed query never reaches daemon`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "snapshot",
      records: [ToolsRig.record],
      nextOffset: 1,
      refusals: [],
    ))
    let first = await rig.call("dispatch_list", arguments: ["scope": "global", "tag": "é"])
    let cursor = try #require(first["result"]["structuredContent"]["cursor"].string)
    let changed = await rig.call(
      "dispatch_list",
      arguments: ["scope": "global", "tag": "é", "cursor": .string(cursor)],
    )
    #expect(changed["result"]["isError"] == true)
    #expect(changed["result"]["content"][0]["text"].string?.contains("cursorInvalid") == true)
    #expect(await rig.daemon.askNames == ["list"])
    await rig.close()
  }

  @Test func `continuation ends successfully and can be replayed`() async throws {
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "snapshot",
      records: [ToolsRig.record],
      nextOffset: 1,
      refusals: [],
    ))
    let first = await rig.call("dispatch_list", arguments: ["scope": "global"])
    let cursor = try #require(first["result"]["structuredContent"]["cursor"].string)
    await rig.daemon.setResult(.listed(
      token: "snapshot",
      records: [],
      nextOffset: nil,
      refusals: [],
    ))
    for _ in 0 ..< 2 {
      let last = await rig.call(
        "dispatch_list",
        arguments: ["scope": "global", "cursor": .string(cursor)],
      )
      #expect(last["result"]["isError"] == false)
      #expect(last["result"]["structuredContent"]["cursor"] == nil)
      #expect(last["result"]["structuredContent"]["dispatches"] == JSON.array([]))
    }
    #expect(await rig.daemon.offsets == [nil, 1, 1])
    await rig.close()
  }
}

//: @use-case:end tools.listing.cursors_remain_bound_to_snapshot_and_session
