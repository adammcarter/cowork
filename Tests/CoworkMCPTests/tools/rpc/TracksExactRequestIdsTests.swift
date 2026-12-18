import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.rpc.tracks-exact-request-ids", .timeLimit(.minutes(1)))
struct TracksExactRequestIdsTests {
  // @use-case:tools.rpc.tracks-exact-request-ids#unit-tests.integer-and-string-ids-are-distinct
  @Test func `integer and string ids are distinct`() async {
    let rig = ToolsRig()
    await rig.send(Self.discover(id: 7))
    await rig.send(Self.discover(id: "7"))
    #expect(await rig.response(id: 7)["result"].object != nil)
    #expect(await rig.response(id: "7")["result"].object != nil)
    #expect(rig.messages.count == 2)
    await rig.close()
  }

  // @use-case:end tools.rpc.tracks-exact-request-ids#unit-tests.integer-and-string-ids-are-distinct

  // @use-case:tools.rpc.tracks-exact-request-ids#unit-tests.invalid-ids
  @Test(arguments: [
    JSON.null,
    JSON.number(0.5),
    JSON.bool(true),
    JSON.string(String(repeating: "x", count: 257))
  ])
  func `invalid ids`(value: JSON) async {
    let rig = ToolsRig()
    await rig.send(Self.discover(id: value))
    #expect(await rig.response(id: .null)["error"]["code"] == -32600)
    await rig.close()
  }

  // @use-case:end tools.rpc.tracks-exact-request-ids#unit-tests.invalid-ids

  // @use-case:tools.rpc.tracks-exact-request-ids#unit-tests.duplicate-does-not-execute-twice
  @Test func `duplicate does not execute twice`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.sendCall("dispatch_status", id: "same", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await eventually { await rig.daemon.statusCount == 1 })
    await rig.sendCall("dispatch_status", id: "same", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await rig.response(id: "same")["error"]["code"] == -32600)
    #expect(await rig.daemon.statusCount == 1)
    await rig.close()
  }

  // @use-case:end tools.rpc.tracks-exact-request-ids#unit-tests.duplicate-does-not-execute-twice

  // @use-case:tools.rpc.tracks-exact-request-ids#unit-tests.unicode-ids-remain-byte-distinct
  @Test func `unicode ids remain byte distinct`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.sendCall("dispatch_status", id: "é", arguments: ["id": .string(ToolsRig.id)])
    await rig.sendCall("dispatch_status", id: "é", arguments: ["id": .string(ToolsRig.id)])
    #expect(await eventually { await rig.daemon.statusCount == 2 })
    #expect(rig.messages.isEmpty)
    await rig.close()
  }

  // @use-case:end tools.rpc.tracks-exact-request-ids#unit-tests.unicode-ids-remain-byte-distinct

  // @use-case:tools.rpc.tracks-exact-request-ids#unit-tests.concurrent-ids
  @Test(.soak) func `concurrent ids`() async {
    let rig = ToolsRig()
    await withTaskGroup(of: Void.self) { group in
      for value in 0 ..< 500 {
        group.addTask {
          let id = JSON.integer(Int64(value))
          await rig.send(Self.discover(id: id))
          #expect(await rig.response(id: id)["result"].object != nil)
        }
      }
    }
    #expect(rig.messages.count == 500)
    await rig.close()
  }
  // @use-case:end tools.rpc.tracks-exact-request-ids#unit-tests.concurrent-ids
}

private extension TracksExactRequestIdsTests {
  static func discover(id: JSON) -> JSON {
    [
      "jsonrpc": "2.0",
      "method": "server/discover",
      "id": id,
      "params": ["_meta": .object(ToolsRig.statelessMeta)],
    ]
  }
}
