import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.rpc.progress-is-correlated-and-bounded")
struct ProgressIsCorrelatedAndBoundedTests {
  // @use-case:tools.rpc.progress-is-correlated-and-bounded#unit-tests.progress-opt-in
  @Test func `progress opt in`() async {
    let rig = ToolsRig()
    _ = await rig.call(
      "dispatch_status",
      arguments: ["id": JSON.string(ToolsRig.id)],
      meta: ["progressToken": "token"],
    )
    let progress = rig.messages.filter { $0["method"] == "notifications/progress" }
    #expect(progress.map { $0["params"]["progress"] } == [0, 1])
    #expect(progress.allSatisfy { $0["params"]["progressToken"] == "token" })
    #expect(await rig.call(
      "dispatch_status",
      arguments: ["id": JSON.string(ToolsRig.id)],
      meta: ["progressToken": true],
    )["error"]["code"] == -32602)
    await rig.close()
  }

  // @use-case:end tools.rpc.progress-is-correlated-and-bounded#unit-tests.progress-opt-in

  // @use-case:tools.rpc.progress-is-correlated-and-bounded#unit-tests.absent-token-is-silent
  @Test func `absent token is silent`() async {
    let rig = ToolsRig()
    _ = await rig.call("dispatch_status", arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(rig.messages.count == 1)
    await rig.close()
  }

  // @use-case:end tools.rpc.progress-is-correlated-and-bounded#unit-tests.absent-token-is-silent

  // @use-case:tools.rpc.progress-is-correlated-and-bounded#unit-tests.independent-tokens
  @Test(.soak) func `independent tokens`() async {
    let rig = ToolsRig()
    await withTaskGroup(of: Void.self) { group in
      for number in 0 ..< 100 {
        group.addTask {
          _ = await rig.call(
            "dispatch_status",
            arguments: ["id": .string(ToolsRig.id)],
            meta: ["progressToken": .integer(Int64(number))],
          )
        }
      }
    }
    let progress = rig.messages.filter { $0["method"] == "notifications/progress" }
    #expect(progress.count == 200)
    for number in 0 ..< 100 {
      #expect(progress.filter { $0["params"]["progressToken"] == .integer(Int64(number)) }
        .map { $0["params"]["progress"] } == [
          0,
          1,
        ])
    }
    await rig.close()
  }
  // @use-case:end tools.rpc.progress-is-correlated-and-bounded#unit-tests.independent-tokens
}
