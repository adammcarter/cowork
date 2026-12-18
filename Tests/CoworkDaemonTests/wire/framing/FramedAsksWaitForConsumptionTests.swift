import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.framing.framed-asks-wait-for-consumption")
struct FramedAsksWaitForConsumptionTests {
  // @use-case:wire.framing.framed-asks-wait-for-consumption#unit-tests.framed-and-decoded-asks-share-credits-and-eof-drains-accepted-frames
  @Test(arguments: [
    0,
    1,
    4,
    64,
  ])
  func `framed and decoded asks share credits and EOF drains accepted frames`(
    _ configured: Int,
  ) async throws {
    let limit = max(1, configured)
    let channel = MemoryChannel()
    let session = SocketSession(over: channel, frameLimit: configured)
    let coder = WireCoder()
    let ask = SessionAsk.sessionRoles(request: "bounded")
    let bytes = try coder.encode(ask) + [
      10,
    ]
    channel.arrive(Array(repeating: bytes, count: limit + 1).flatMap(\.self))
    channel.hangUp()
    await session.say(.serving(notes: [], resuming: []))
    let stream = await session.asks()
    #expect(await eventually { await session.pendingFrameCount == limit })
    var count = 0
    for await _ in stream {
      count += 1
    }
    #expect(count == limit + 1)
    #expect(await session.peakPendingFrameCount == limit)
    await session.close()
  }

  // @use-case:end wire.framing.framed-asks-wait-for-consumption#unit-tests.framed-and-decoded-asks-share-credits-and-eof-drains-accepted-frames

  // @use-case:wire.framing.framed-asks-wait-for-consumption#unit-tests.close-wakes-a-full-frame-queue
  @Test func `close wakes a full frame queue`() async {
    let channel = MemoryChannel()
    let session = SocketSession(over: channel, frameLimit: 1)
    channel.arrive(Array("one\ntwo\nthree\n".utf8))
    await session.say(.serving(notes: [], resuming: []))
    #expect(await eventually { await session.pendingFrameCount == 1 })
    await session.close()
    #expect(await session.pendingFrameCount == 0)
  }

  // @use-case:end wire.framing.framed-asks-wait-for-consumption#unit-tests.close-wakes-a-full-frame-queue

  // @use-case:wire.framing.framed-asks-wait-for-consumption#unit-tests.session-flood-plateaus-in-both-queues-and-kernel-send-waits
  @Test(.soak) func `session flood plateaus in both queues and kernel send waits`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, inboundBudget: 4096)
    let session = SocketSession(over: channel, frameLimit: 4)
    let stream = await session.asks()
    let line = try WireCoder().encode(SessionAsk.sessionRoles(request: "bounded")) + [
      10,
    ]
    // First park the frame reader, then fill the byte queue. Observing the
    // byte high water alone can race the parser's first dequeue under load.
    await pair.theySay(Array(repeating: line, count: 5).flatMap(\.self))
    #expect(await eventually { await session.readerPausedForFrames })
    let suffix = (0 ..< 4096).map { line[$0 % line.count] }
    await pair.theySay(suffix)
    var sent = 5 * line.count + suffix.count
    #expect(await eventually { await channel.queuedByteCount == 4096 })
    #expect(await session.pendingFrameCount == 4)
    while true {
      let offset = sent % line.count
      let count = line[offset...].withUnsafeBytes {
        Darwin.write(pair.theirs, $0.baseAddress, $0.count)
      }
      guard count > 0 else { break }
      sent += count
    }
    for _ in 0 ..< 50 {
      let count = line.withUnsafeBytes { Darwin.write(pair.theirs, $0.baseAddress, $0.count) }
      #expect(count == -1)
      #expect(errno == EAGAIN || errno == EWOULDBLOCK)
      #expect(await session.pendingFrameBytes == 4 * (line.count - 1))
      #expect(await channel.queuedByteCount == 4096)
      try? await Task.sleep(for: .milliseconds(2))
    }
    _ = shutdown(pair.theirs, SHUT_WR)
    var delivered = 0
    for await _ in stream {
      delivered += 1
    }
    #expect(delivered == sent / line.count)
    #expect(await session.peakPendingFrameCount == 4)
    let rawPeak = await channel.peakQueuedByteCount
    let framePeak = await session.peakPendingFrameCount
    print("transport-session-measurement rawPeak=\(rawPeak)"
      + " framePeak=\(framePeak) delivered=\(delivered)")
    await session.close()
  }
  // @use-case:end wire.framing.framed-asks-wait-for-consumption#unit-tests.session-flood-plateaus-in-both-queues-and-kernel-send-waits
}
