import CoworkContract
import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.framing.framed-asks-wait-for-consumption", .timeLimit(.minutes(1)))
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
    let watcher = MockCountWatcher()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      frameLimit: configured,
      watching: watcher,
    )
    let coder = WireCoder()
    let ask = SessionAsk.retireIfAlone(request: "bounded")
    let bytes = try coder.encode(ask) + [
      10,
    ]
    channel.arrive(Array(repeating: bytes, count: limit + 1).flatMap(\.self))
    channel.hangUp()
    await session.say(.serving(notes: [], resuming: []))
    let stream = await session.asks()
    #expect(await watcher.until(SocketSession.heldKey, is: limit))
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
    let watcher = MockCountWatcher()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      frameLimit: 1,
      watching: watcher,
    )
    channel.arrive(Array("one\ntwo\nthree\n".utf8))
    await session.say(.serving(notes: [], resuming: []))
    #expect(await watcher.until(SocketSession.pausedKey, is: 1), "the reader is held at one frame")
    #expect(await session.pendingFrameCount == 1)
    await session.close()
    #expect(await session.pendingFrameCount == 0)
  }

  // @use-case:end wire.framing.framed-asks-wait-for-consumption#unit-tests.close-wakes-a-full-frame-queue

  // @use-case:wire.framing.framed-asks-wait-for-consumption#unit-tests.session-flood-plateaus-in-both-queues-and-kernel-send-waits
  @Test(.soak) func `session flood plateaus in both queues and kernel send waits`() async throws {
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let channel = DescriptorChannel(descriptor: pair.mine, inboundBudget: 4096, watching: watcher)
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      frameLimit: 4,
      watching: watcher,
    )
    let stream = await session.asks()
    let line = try WireCoder().encode(SessionAsk.retireIfAlone(request: "bounded")) + [
      10,
    ]
    // First park the frame reader, then fill the byte queue. Observing the
    // byte high water alone can race the parser's first dequeue under load.
    await pair.theySay(Array(repeating: line, count: 5).flatMap(\.self))
    #expect(await watcher.until(SocketSession.pausedKey, is: 1))
    let suffix = (0 ..< 4096).map { line[$0 % line.count] }
    await pair.theySay(suffix)
    var sent = 5 * line.count + suffix.count
    #expect(await watcher.until(DescriptorChannel.queuedKey, is: 4096))
    #expect(await watcher.until(DescriptorChannel.pausedKey, is: 1), "the byte reader holds too")
    #expect(await session.pendingFrameCount == 4)
    while true {
      let offset = sent % line.count
      let count = line[offset...].withUnsafeBytes {
        Darwin.write(pair.theirs, $0.baseAddress, $0.count)
      }
      guard count > 0 else { break }
      sent += count
    }
    // The kernel refuses more and both queues hold at their bounds. That
    // neither ever held more is the two peaks, read after the drain.
    let refused = line.withUnsafeBytes { Darwin.write(pair.theirs, $0.baseAddress, $0.count) }
    #expect(refused == -1)
    #expect(errno == EAGAIN || errno == EWOULDBLOCK)
    #expect(await session.pendingFrameBytes == 4 * (line.count - 1))
    #expect(await channel.queuedByteCount == 4096)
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
