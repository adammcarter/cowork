import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.rpc.cancellation-releases-only-the-call")
struct CancellationReleasesOnlyTheCallTests {
  // @use-case:tools.rpc.cancellation-releases-only-the-call#unit-tests.cancels-wait-only
  @Test(arguments: ["notifications/cancelled", "$/cancelRequest"])
  func `cancels the held call only`(method: String) async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.sendCall("dispatch_status", id: "held", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await eventually { await rig.daemon.statusCount == 1 })
    let key = method == "notifications/cancelled" ? "requestId" : "id"
    await rig.send([
      "jsonrpc": "2.0",
      "method": JSON.string(method),
      "params": .object([key: "held"]),
    ])
    #expect(await eventually { await rig.daemon.cancelled == 1 })
    #expect(await rig.request("ping")["result"] == JSON.object([:]))
    #expect(!rig.messages.contains { $0["id"] == "held" })
    await rig.send(["jsonrpc": "2.0", "method": "ping", "id": "held"])
    #expect(await rig.response(id: "held")["result"] == JSON.object([:]))
    await rig.close()
  }
  // @use-case:end tools.rpc.cancellation-releases-only-the-call#unit-tests.cancels-wait-only
}
