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
    #expect(await eventually { await first.daemon.statusCount == 1 })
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
    #expect(await eventually { channel.pushAttempts > 0 })
    channel.hangUp()
    #expect(await eventually { await daemon.closes == 1 })
    // Release if the assertion fails so a broken implementation cannot hang the suite.
    #expect(await eventually { channel.releases > 0 })
    channel.makeRoom(.unlimited)
    await task.value
  }

  // @use-case:end tools.session.disconnect-closes-one-session#unit-tests.eof-unblocks-a-stalled-writer

  // @use-case:tools.session.disconnect-closes-one-session#unit-tests.real-stdio-pair
  @Test func `real stdio pair`() async throws {
    let child = try await spawnProbe()
    let input = try #require(child as? any ConversationInput)
    let timeout = Task { try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled {
        await child.stop(gracePeriod: .zero)
      }
    }
    var cache = LineFrames()
    var replies: [JSON] = []
    var ending: Int32?
    for await event in child.events {
      if case let .output(.stdout, data) = event {
        for frame in cache.take(data) {
          if case let .message(line) = frame {
            try replies.append(JSONDecoder().decode(
              JSON.self,
              from: Data(line.utf8),
            ))
          }
        }
        if replies.count == 2 {
          await input.closeInput()
        }
      }
      if case let .exited(code) = event {
        ending = code
      }
    }
    timeout.cancel()
    #expect(ending == 0)
    #expect(replies.count == 2)
    #expect(replies
      .first { $0["id"] == 2 }?["result"]["structuredContent"]["id"] == .string(ToolsRig.id))
  }
  // @use-case:end tools.session.disconnect-closes-one-session#unit-tests.real-stdio-pair
}

private extension DisconnectClosesOneSessionTests {
  func spawnProbe() async throws -> any ProcessHandle {
    let path = try #require(PackageRoot.product("MCPProbe"), "MCPProbe must be built")
    let frames: [JSON] = [
      ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": [
        "name": "dispatch_status", "arguments": ["id": .string(ToolsRig.id)],
        "_meta": .object(ToolsRig.statelessMeta),
      ]],
      ["jsonrpc": "2.0", "id": 3, "method": "tools/list", "params": [
        "_meta": .object(ToolsRig.statelessMeta),
      ]],
    ]
    let bytes: [UInt8] = try frames.flatMap { try $0.bytes() + [UInt8(10)] }
    return try await ProcessSpawner().spawn(ProcessSpec(
      executable: URL(filePath: path).path,
      arguments: [],
      environment: [:],
      stdin: Data(bytes),
      keepInputOpen: true,
    ))
  }
}
