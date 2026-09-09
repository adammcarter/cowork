import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.session.disconnect_closes_one_session
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.session.disconnect_closes_one_session")
struct DisconnectClosesOneSessionTests {
  @Test func `eof cancels only own pair`() async {
    let first = ToolsRig()
    let second = ToolsRig()
    await first.daemon.holdWaits()
    await first.sendCall("dispatch_wait", id: 1, arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await eventually { await first.daemon.waitCount == 1 })
    await first.close()
    #expect(await first.daemon.closes == 1)
    #expect(first.messages.isEmpty)
    #expect(await second.request("ping")["result"] == JSON.object([:]))
    await second.close()
  }

  @Test func `eof unblocks A stalled writer`() async {
    let channel = MemoryChannel(room: .none)
    let daemon = MemoryToolDaemon()
    let server = toolServer(input: channel, output: channel, daemon: daemon, hello: ToolsRig.hello)
    let task = Task { await server.run() }
    channel.arrive(Array("{\"jsonrpc\":\"2.0\",\"method\":\"ping\",\"id\":1}\n".utf8))
    #expect(await eventually { channel.pushAttempts > 0 })
    channel.hangUp()
    #expect(await eventually { await daemon.closes == 1 })
    // Release if the assertion fails so a broken implementation cannot hang the suite.
    #expect(await eventually { channel.releases > 0 })
    channel.makeRoom(.unlimited)
    await task.value
  }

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
        if replies.count == 3 {
          await input.closeInput()
        }
      }
      if case let .exited(code) = event {
        ending = code
      }
    }
    timeout.cancel()
    #expect(ending == 0)
    #expect(replies.count == 3)
    #expect(replies
      .first { $0["id"] == 2 }?["result"]["structuredContent"]["id"] == .string(ToolsRig.id))
  }
}

private extension DisconnectClosesOneSessionTests {
  func spawnProbe() async throws -> any ProcessHandle {
    let paths = [".build/out/Products/Debug/MCPProbe", ".build/debug/MCPProbe"]
    let path = try #require(paths.first { FileManager.default.isExecutableFile(atPath: $0) })
    let frames: [JSON] = [
      ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
        "protocolVersion": "2025-06-18", "capabilities": [:],
        "clientInfo": ["name": "real-client", "version": "1"],
      ]],
      ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": [
        "name": "dispatch_status", "arguments": ["id": .string(ToolsRig.id)],
      ]],
      ["jsonrpc": "2.0", "id": 3, "method": "tools/list"],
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

//: @use-case:end tools.session.disconnect_closes_one_session
