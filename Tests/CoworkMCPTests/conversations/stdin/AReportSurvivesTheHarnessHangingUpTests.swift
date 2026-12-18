import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.stdin.a-report-survives-the-harness-hanging-up")
struct AReportSurvivesTheHarnessHangingUpTests {
  // @use-case:conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-report-posted-before-the-hang-up-still-lands
  @Test func `a report posted before the hang up still lands`() async throws {
    let journal = FileManager.default.temporaryDirectory
      .appending(path: "cowork-hangup-\(UUID().uuidString).log")
    defer { try? FileManager.default.removeItem(at: journal) }
    let run = try await Self.probe(journal: journal, hangingUpAtOnce: true)
    #expect(run.exit == 0)
    let landed = try #require(try? String(contentsOf: journal, encoding: .utf8))
    #expect(landed.contains("declare"))
    let reply = try #require(run.replies.first { $0["id"] == 2 })
    #expect(reply["result"]["structuredContent"]["declared"] == true)
  }

  // @use-case:end conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-report-posted-before-the-hang-up-still-lands

  // @use-case:conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-call-waiting-on-a-person-gives-up-on-the-hang-up
  @Test func `a call waiting on a person gives up on the hang up`() async throws {
    let channel = MemoryChannel(room: .unlimited)
    let daemon = MemoryToolDaemon()
    var outstanding = ConversationJournal()
    outstanding.questions = [QuestionExchange(number: 1, text: "Which way?")]
    await daemon.setResult(.conversation(outstanding))
    let hangUp = HangUp()
    let server = toolServer(
      input: channel,
      output: channel,
      daemon: daemon,
      hello: ToolsRig.hello,
      handlers: childTools(
        daemon: daemon,
        environment: ["COWORK_DISPATCH_ID": ToolsRig.id],
        hangUp: hangUp,
      ),
      hangUp: hangUp,
    )
    let running = Task { await server.run() }
    try channel.arrive(Self.frame(name: "ask_parent", arguments: ["question": "Which way?"], id: 1))
    #expect(await eventually { await daemon.recordedAsks.count >= 2 })
    channel.hangUp()
    await running.value
    let replies = Self.replies(channel.pushed)
    #expect(replies.contains { $0["id"] == 1 })
  }

  // @use-case:end conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-call-waiting-on-a-person-gives-up-on-the-hang-up

  // @use-case:conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.an-ordinary-session-still-cancels-its-calls
  @Test func `an ordinary session still cancels its calls`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.sendCall("dispatch_status", id: 1, arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await eventually { await rig.daemon.statusCount == 1 })
    await rig.close()
    #expect(await rig.daemon.closes == 1)
    #expect(rig.messages.isEmpty)
  }
  // @use-case:end conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.an-ordinary-session-still-cancels-its-calls
}

private extension AReportSurvivesTheHarnessHangingUpTests {
  struct Run {
    let replies: [JSON]
    let exit: Int32?
  }

  static func probe(journal: URL, hangingUpAtOnce: Bool) async throws -> Run {
    let path = try #require(PackageRoot.product("MCPProbe"), "MCPProbe must be built")
    let frames: [JSON] = [
      ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
        "protocolVersion": "2025-06-18", "capabilities": [:],
        "clientInfo": ["name": "harness", "version": "1"],
      ]],
      ["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": [
        "name": "finish",
        "arguments": ["outcome": "succeeded", "summary": "Done", "deliverables": []],
      ]],
    ]
    let bytes: [UInt8] = try frames.flatMap { try $0.bytes() + [UInt8(10)] }
    let child = try await ProcessSpawner().spawn(ProcessSpec(
      executable: URL(filePath: path).path,
      arguments: [],
      environment: [
        "COWORK_DISPATCH_ID": ToolsRig.id,
        "COWORK_PROBE_JOURNAL": journal.path,
      ],
      stdin: Data(bytes),
      keepInputOpen: !hangingUpAtOnce,
    ))
    let timeout = Task { try? await Task.sleep(for: .seconds(10))
      if !Task.isCancelled {
        await child.stop(gracePeriod: .zero)
      }
    }
    var cache = LineFrames()
    var replies: [JSON] = []
    var exit: Int32?
    for await event in child.events {
      if case let .output(.stdout, data) = event {
        replies += Self.decoded(cache.take(data))
      }
      if case let .exited(code) = event {
        exit = code
      }
    }
    timeout.cancel()
    return Run(replies: replies, exit: exit)
  }

  static func frame(name: String, arguments: JSON, id: Int64) throws -> [UInt8] {
    let value: JSON = [
      "jsonrpc": "2.0", "id": .integer(id),
      "method": "tools/call", "params": ["name": .string(name), "arguments": arguments],
    ]
    return try value.bytes() + [10]
  }

  static func replies(_ pushed: [UInt8]) -> [JSON] {
    var cache = LineFrames()
    return decoded(cache.take(pushed))
  }

  static func decoded(_ frames: [Framed]) -> [JSON] {
    frames.compactMap { frame in
      guard case let .message(line) = frame else { return nil }
      return try? JSONDecoder().decode(JSON.self, from: Data(line.utf8))
    }
  }
}
