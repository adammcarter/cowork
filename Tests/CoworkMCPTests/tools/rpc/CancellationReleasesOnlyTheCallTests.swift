import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.rpc.cancellation-releases-only-the-call", .timeLimit(.minutes(1)))
struct CancellationReleasesOnlyTheCallTests {
  // @use-case:tools.rpc.cancellation-releases-only-the-call#unit-tests.cancels-wait-only
  @Test func `cancels the held call only`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.sendCall("dispatch_status", id: "held", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await eventually { await rig.daemon.statusCount == 1 })
    await rig.send([
      "jsonrpc": "2.0",
      "method": "notifications/cancelled",
      "params": ["requestId": "held"],
    ])
    #expect(await eventually { await rig.daemon.cancelled == 1 })
    #expect(await rig.request("server/discover")["result"].object != nil)
    #expect(!rig.messages.contains { $0["id"] == "held" })
    await rig.send([
      "jsonrpc": "2.0",
      "method": "server/discover",
      "id": "held",
      "params": ["_meta": .object(ToolsRig.statelessMeta)],
    ])
    #expect(await rig.response(id: "held")["result"].object != nil)
    await rig.close()
  }
  // @use-case:end tools.rpc.cancellation-releases-only-the-call#unit-tests.cancels-wait-only
}
