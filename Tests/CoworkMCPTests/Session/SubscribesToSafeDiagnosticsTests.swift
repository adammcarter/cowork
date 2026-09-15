import CoworkDaemon

//: @use-case:tools.session.subscribes_to_safe_diagnostics
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.session.subscribes_to_safe_diagnostics")
struct SubscribesToSafeDiagnosticsTests {
  @Test func subscription() async {
    let rig = ToolsRig()
    #expect(await rig.initialize()["result"]["capabilities"]["logging"].object != nil)
    #expect(await rig
      .request("logging/setLevel", params: ["level": "secret"])["error"]["code"] == -32602)
    #expect(await rig.request("logging/setLevel", params: ["level": "info"])["result"]
      .object != nil)
    var record = ToolsRig.record
    await rig.daemon.setResult(.listed(
      token: "snap",
      records: [record],
      nextOffset: nil,
      refusals: [],
    ))
    #expect(await eventually {
      rig.messages.contains { $0["params"]["data"]["event"] == "worker.spawned" }
    })
    record.ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    record.completion = Completion(at: Date(), processObserved: true)
    await rig.daemon.setResult(.listed(
      token: "snap",
      records: [record],
      nextOffset: nil,
      refusals: [],
    ))
    #expect(await eventually {
      rig.messages.contains { $0["params"]["data"]["event"] == "worker.reaped" }
    })
    let logs = rig.messages.filter { $0["method"] == "notifications/message" }
    #expect(logs.allSatisfy { $0["params"]["logger"] == "cowork" })
    #expect(logs.allSatisfy { !String(describing: $0).contains("Read testing") })
    #expect(logs.filter { $0["params"]["data"]["event"] == "worker.reaped" }.count == 1)
    await rig.close()
  }

  @Test func threshold() async {
    let rig = ToolsRig()
    _ = await rig.request("logging/setLevel", params: ["level": "emergency"])
    await rig.daemon.setResult(.listed(
      token: "snap",
      records: [ToolsRig.record],
      nextOffset: nil,
      refusals: [],
    ))
    _ = await eventually { await rig.daemon.askNames.contains("list") }
    #expect(rig.messages.allSatisfy { $0["method"] != "notifications/message" })
    await rig.close()
  }

  @Test func `configuration and faults carry no private text`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.backends(BackendsListing(rows: [])))
    _ = await rig.request("logging/setLevel", params: ["level": "info"])
    #expect(await eventually {
      rig.messages.contains { $0["params"]["data"]["event"] == "configuration.loaded" }
    })
    var record = ToolsRig.record
    record.task = "PRIVATE-TASK"
    record.continuation = "PRIVATE-HANDLE"
    record.settlementFault = "PRIVATE-PATH"
    await rig.daemon.setResult(.listed(
      token: "snap",
      records: [record],
      nextOffset: nil,
      refusals: [],
    ))
    #expect(await eventually {
      rig.messages.contains { $0["params"]["data"]["event"] == "settlement.faulted" }
    })
    let logs = rig.messages.filter { $0["method"] == "notifications/message" }
    #expect(logs.allSatisfy { !String(describing: $0).contains("PRIVATE-") })
    await rig.close()
  }

  @Test(.soak) func `repeated subscriptions do not duplicate observers`() async {
    let rig = ToolsRig()
    await rig.daemon.setResult(.listed(
      token: "snap",
      records: [ToolsRig.record],
      nextOffset: nil,
      refusals: [],
    ))
    await withTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { _ = await rig.request("logging/setLevel", params: ["level": "info"]) }
      }
    }
    #expect(await eventually {
      rig.messages.contains { $0["params"]["data"]["event"] == "worker.spawned" }
    })
    #expect(rig.messages.filter { $0["params"]["data"]["event"] == "worker.spawned" }.count == 1)
    await rig.close()
  }
}

//: @use-case:end tools.session.subscribes_to_safe_diagnostics
