import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.rpc.batches-and-notifications-follow-legacy")
struct BatchesAndNotificationsFollowLegacyTests {
  // @use-case:tools.rpc.batches-and-notifications-follow-legacy#unit-tests.mixed-batch-and-invalid-members
  @Test func `mixed batch and invalid members`() async {
    let rig = ToolsRig()
    await rig.send([
      ["jsonrpc": "2.0", "method": "ping", "id": 1],
      ["jsonrpc": "2.0", "method": "notifications/initialized"],
      42,
      ["jsonrpc": "2.0", "method": "ping", "id": 2],
    ])
    #expect(await eventually { rig.channel.lines.count == 1 })
    let batch = rig.messages.first?.array
    #expect(batch?.count == 3)
    #expect(batch?[0]["id"] == 1)
    #expect(batch?[1]["error"]["code"] == -32600)
    #expect(batch?[2]["id"] == 2)
    await rig.close()
  }

  // @use-case:end tools.rpc.batches-and-notifications-follow-legacy#unit-tests.mixed-batch-and-invalid-members

  // @use-case:tools.rpc.batches-and-notifications-follow-legacy#unit-tests.notifications-and-responses-are-silent
  @Test func `notifications and responses are silent`() async {
    let rig = ToolsRig()
    await rig.send([["jsonrpc": "2.0", "method": "unknown"]])
    await rig.send(["jsonrpc": "2.0", "id": 99, "result": [:]])
    _ = await rig.request("ping")
    #expect(rig.messages.count == 1)
    await rig.close()
  }

  // @use-case:end tools.rpc.batches-and-notifications-follow-legacy#unit-tests.notifications-and-responses-are-silent

  // @use-case:tools.rpc.batches-and-notifications-follow-legacy#unit-tests.empty-batch-is-invalid
  @Test func `empty batch is invalid`() async {
    let rig = ToolsRig()
    await rig.send([])
    #expect(await rig.response(id: .null)["error"]["code"] == -32600)
    await rig.close()
  }

  // @use-case:end tools.rpc.batches-and-notifications-follow-legacy#unit-tests.empty-batch-is-invalid

  // @use-case:tools.rpc.batches-and-notifications-follow-legacy#unit-tests.held-batch-does-not-block-input-or-cancellation
  @Test func `held batch does not block input or cancellation`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.send([
      ["jsonrpc": "2.0", "id": "held", "method": "tools/call", "params": [
        "name": "dispatch_status", "arguments": ["id": .string(ToolsRig.id)],
      ]],
      ["jsonrpc": "2.0", "id": "batch-ping", "method": "ping"],
    ])
    #expect(await eventually { await rig.daemon.statusCount == 1 })
    #expect(await rig.request("ping")["result"] == JSON.object([:]))
    await rig.send([
      "jsonrpc": "2.0",
      "method": "notifications/cancelled",
      "params": ["requestId": "held"],
    ])
    #expect(await eventually { rig.messages.contains { $0.array != nil } })
    let batch = rig.messages.first { $0.array != nil }?.array
    #expect(batch?.count == 1)
    #expect(batch?.first?["id"] == "batch-ping")
    await rig.close()
  }
  // @use-case:end tools.rpc.batches-and-notifications-follow-legacy#unit-tests.held-batch-does-not-block-input-or-cancellation
}
