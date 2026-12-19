import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.session.disconnect-closes-one-session", .timeLimit(.minutes(1)))
struct DisconnectClosesOneSessionTests {
  // @use-case:tools.session.disconnect-closes-one-session#unit-tests.eof-cancels-only-own-pair
  @Test func `eof cancels only own pair`() async {
    let first = ToolsRig()
    let second = ToolsRig()
    await first.daemon.holdStatus()
    await first.sendCall("dispatch_status", id: 1, arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await first.daemon.until { $0.statusCount == 1 })
    await first.close()
    #expect(await first.daemon.closes == 1)
    #expect(first.messages.isEmpty)
    #expect(await second.request("server/discover")["result"].object != nil)
    await second.close()
  }

  // @use-case:end tools.session.disconnect-closes-one-session#unit-tests.eof-cancels-only-own-pair

  // @use-case:tools.session.disconnect-closes-one-session#unit-tests.eof-unblocks-a-stalled-writer
  @Test func `eof unblocks A stalled writer`() async throws {
    let channel = MemoryChannel(room: .none)
    let daemon = MemoryToolDaemon()
    let server = sdkToolServer(
      input: channel,
      output: channel,
      daemon: daemon,
      hello: ToolsRig.hello,
      diagnostics: MemoryDiagnosticLines(),
    )
    let task = Task { await server.run() }
    let discover: JSON = [
      "jsonrpc": "2.0",
      "method": "server/discover",
      "id": 1,
      "params": ["_meta": .object(ToolsRig.statelessMeta)],
    ]
    try channel.arrive(discover.bytes() + [10])
    #expect(await channel.until { $0.pushAttempts > 0 })
    channel.hangUp()
    #expect(await daemon.until { $0.closes == 1 })
    // Release if the assertion fails so a broken implementation cannot hang the suite.
    #expect(await channel.until { $0.releases > 0 })
    channel.makeRoom(.unlimited)
    await task.value
  }

  // @use-case:end tools.session.disconnect-closes-one-session#unit-tests.eof-unblocks-a-stalled-writer
}
