import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.framing.hostile-frames-do-not-kill-the-session", .timeLimit(.minutes(1)))
struct HostileFramesDoNotKillTheSessionTests {
  // @use-case:tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.bad-frame-then-good
  @Test(arguments: [
    ("{", -32700),
    ("true", -32600),
    (Self.wrongVersion, -32600),
    (String(repeating: "[", count: 70) + "0" + String(repeating: "]", count: 70), -32700),
  ])
  func `bad frame then good`(frame: String, code: Int) async {
    let rig = ToolsRig()
    rig.channel.arrive(Array((frame + "\n").utf8))
    #expect(await rig.channel.until { _ in !rig.messages.isEmpty })
    #expect(rig.messages[0]["error"]["code"] == .integer(Int64(code)))
    #expect(await rig.request("server/discover")["result"].object != nil)
    await rig.close()
  }

  // @use-case:end tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.bad-frame-then-good

  // @use-case:tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.oversized-invalid-and-fragmented-bytes
  @Test func `oversized invalid and fragmented bytes`() async throws {
    let rig = ToolsRig()
    rig.channel.arrive([255, 10])
    rig.channel.arrive(Array(repeating: 120, count: 4 * 1024 * 1024 + 1))
    rig.channel.arrive(Array("discarded\n\n".utf8))
    let request: JSON = [
      "jsonrpc": "2.0",
      "method": "server/discover",
      "id": "é",
      "params": ["_meta": .object(ToolsRig.statelessMeta)],
    ]
    for byte in try request.bytes() + [10] {
      rig.channel.arrive([byte])
    }
    #expect(await rig.response(id: "é")["result"].object != nil)
    #expect(rig.messages.filter { $0["error"].object != nil }.count == 2)
    await rig.close()
  }

  // @use-case:end tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.oversized-invalid-and-fragmented-bytes

  // @use-case:tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.buffered-input-precedes-live-input-and-eof
  @Test(.soak) func `buffered input precedes live input and EOF`() async {
    let channel = MemoryChannel()
    let buffered = Array(repeating: [
      UInt8(255),
      10,
    ], count: 10000)
    let live = Array(repeating: Array("ping\n".utf8), count: 10000)
    for chunk in buffered {
      channel.arrive(chunk)
    }
    let producer = Task {
      for chunk in live {
        channel.arrive(chunk)
        await Task.yield()
      }
      channel.hangUp()
    }
    var received: [[UInt8]] = []
    for await chunk in channel.bytes() {
      received.append(chunk)
    }
    await producer.value
    #expect(received.count == buffered.count + live.count)
    let ordered = received.elementsEqual(buffered + live)
    #expect(ordered)
  }

  // @use-case:end tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.buffered-input-precedes-live-input-and-eof

  // @use-case:tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.flood
  @Test(.soak) func flood() async {
    let rig = ToolsRig()
    for _ in 0 ..< 1000 {
      rig.channel.arrive(Array("{\n".utf8))
    }
    #expect(await rig.request("server/discover")["result"].object != nil)
    #expect(rig.messages.count == 1001)
    await rig.close()
  }
  // @use-case:end tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.flood
}

private extension HostileFramesDoNotKillTheSessionTests {
  /// A request the session would answer, but for its JSON-RPC version.
  static let wrongVersion =
    #"{"jsonrpc":"1.0","method":"server/discover","id":1,"params":{"_meta":"# +
    String(decoding: (try? JSON.object(ToolsRig.statelessMeta).bytes()) ?? [], as: UTF8.self) + "}}"
}
