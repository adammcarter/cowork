import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.session.initializes-once-and-introduces-the-session")
struct InitializesOnceAndIntroducesTheSessionTests {
  // @use-case:tools.session.initializes-once-and-introduces-the-session#unit-tests.negotiates-and-says-hello-once
  @Test
  func `the session says hello once as it starts and an initialize is refused`() async {
    let rig = ToolsRig()

    let refused = await rig.request("initialize", params: [
      "protocolVersion": "2025-11-25",
      "capabilities": [:],
      "clientInfo": ["name": "test", "version": "1"],
    ])
    _ = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
    _ = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])

    #expect(refused["result"] == .null)
    #expect(refused["error"]["code"].integer != nil)
    #expect(await rig.daemon.hellos.count == 1)
    #expect(await rig.daemon.hellos.first?.origin.session == "session-one")
    #expect(await rig.request("server/discover")["result"].object != nil)
    await rig.close()
  }

  // @use-case:end tools.session.initializes-once-and-introduces-the-session#unit-tests.negotiates-and-says-hello-once

  // @use-case:tools.session.initializes-once-and-introduces-the-session#unit-tests.concurrent-initialization-and-reads
  @Test(.soak)
  func `racing first calls say hello once`() async {
    let rig = ToolsRig()

    await withTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 100 {
        group.addTask {
          _ = await rig.call("dispatch_status", arguments: ["id": .string(ToolsRig.id)])
        }
      }
    }

    #expect(await rig.daemon.hellos.count == 1)
    #expect(rig.messages.filter { $0["result"]["isError"] == false }.count == 100)
    await rig.close()
  }
  // @use-case:end tools.session.initializes-once-and-introduces-the-session#unit-tests.concurrent-initialization-and-reads
}
