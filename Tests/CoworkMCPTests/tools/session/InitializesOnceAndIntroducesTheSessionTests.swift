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
  @Test func `negotiates and says hello once`() async {
    let rig = ToolsRig()
    let result = await rig.initialize(version: "unknown")
    #expect(result["result"]["protocolVersion"] == "2025-11-25")
    #expect(result["result"]["capabilities"]["tools"].object != nil)
    #expect(await rig.daemon.hellos.count == 1)
    #expect(await rig.daemon.hellos.first?.origin.session == "session-one")
    #expect(await rig.initialize()["error"]["code"] == -32600)
    #expect(await rig.request("ping")["result"] == JSON.object([:]))
    await rig.close()
  }

  // @use-case:end tools.session.initializes-once-and-introduces-the-session#unit-tests.negotiates-and-says-hello-once

  // @use-case:tools.session.initializes-once-and-introduces-the-session#unit-tests.malformed-does-not-consume-initialization
  @Test func `malformed does not consume initialization`() async {
    let rig = ToolsRig()
    #expect(await rig.request("initialize", params: [:])["error"]["code"] == -32602)
    #expect(await rig
      .initialize(version: "2024-11-05")["result"]["protocolVersion"] == "2024-11-05")
    await rig.close()
  }

  // @use-case:end tools.session.initializes-once-and-introduces-the-session#unit-tests.malformed-does-not-consume-initialization

  // @use-case:tools.session.initializes-once-and-introduces-the-session#unit-tests.concurrent-initialization-and-reads
  @Test(.soak) func `concurrent initialization and reads`() async {
    let rig = ToolsRig()
    await withTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { _ = await rig.initialize() }
        group.addTask { _ = await rig.call(
          "dispatch_status",
          arguments: ["id": .string(ToolsRig.id)],
        ) }
      }
    }
    #expect(await rig.daemon.hellos.count == 1)
    #expect(rig.messages.filter { $0["result"]["protocolVersion"].string != nil }.count == 1)
    await rig.close()
  }
  // @use-case:end tools.session.initializes-once-and-introduces-the-session#unit-tests.concurrent-initialization-and-reads
}
