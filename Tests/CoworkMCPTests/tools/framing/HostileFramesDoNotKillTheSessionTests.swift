import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.framing.hostile-frames-do-not-kill-the-session")
struct HostileFramesDoNotKillTheSessionTests {
  // @use-case:tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.bad-frame-then-good
  @Test(arguments: [
    "{",
    "true",
    "{\"jsonrpc\":\"1.0\",\"method\":\"ping\",\"id\":1}",
    String(repeating: "[", count: 70) + "0" + String(repeating: "]", count: 70),
  ])
  func `bad frame then good`(frame: String) async {
    let rig = ToolsRig()
    rig.channel.arrive(Array((frame + "\n").utf8))
    #expect(await eventually { !rig.messages.isEmpty })
    #expect(rig.messages[0]["error"].object != nil)
    #expect(await rig.request("ping")["result"] == JSON.object([:]))
    await rig.close()
  }

  // @use-case:end tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.bad-frame-then-good

  // @use-case:tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.oversized-invalid-and-fragmented-bytes
  @Test func `oversized invalid and fragmented bytes`() async {
    let rig = ToolsRig()
    rig.channel.arrive([255, 10])
    rig.channel.arrive(Array(repeating: 120, count: 4 * 1024 * 1024 + 1))
    rig.channel.arrive(Array("discarded\n\n".utf8))
    let frame = Array("{\"jsonrpc\":\"2.0\",\"method\":\"ping\",\"id\":\"é\"}\n".utf8)
    for byte in frame {
      rig.channel.arrive([byte])
    }
    #expect(await rig.response(id: "é")["result"] == JSON.object([:]))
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
    #expect(await rig.request("ping")["result"] == JSON.object([:]))
    #expect(rig.messages.count == 1001)
    await rig.close()
  }
  // @use-case:end tools.framing.hostile-frames-do-not-kill-the-session#unit-tests.flood
}
