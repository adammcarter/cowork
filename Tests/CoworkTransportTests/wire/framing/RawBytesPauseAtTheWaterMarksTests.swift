import Darwin
import Testing
import TestSupport
@testable import CoworkTransport

@Suite("wire.framing.raw-bytes-pause-at-the-water-marks", .timeLimit(.minutes(1)))
struct RawBytesPauseAtTheWaterMarksTests {
  // @use-case:wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.capacity-pauses-and-drainage-preserves-bytes
  @Test(arguments: [
    0,
    1,
    17,
    65536,
  ])
  func `capacity pauses and drainage preserves bytes`(_ configured: Int) async {
    let limit = max(1, configured)
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let channel = DescriptorChannel(
      descriptor: pair.mine,
      inboundBudget: configured,
      watching: watcher,
    )
    let stream = await channel.bytes()
    let sent = Array(repeating: UInt8(65), count: limit + 1)
    let writer = Task {
      await pair.theySay(sent)
      _ = shutdown(pair.theirs, SHUT_WR)
    }
    #expect(await watcher.until(DescriptorChannel.queuedKey, is: limit))
    #expect(await channel.peakQueuedByteCount == limit)
    var received: [UInt8] = []
    for await chunk in stream {
      received += chunk
    }
    #expect(received == sent)
    await writer.value
    await channel.letGo()
    #expect(await channel.readerHasStopped)
  }

  // @use-case:end wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.capacity-pauses-and-drainage-preserves-bytes

  // @use-case:wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.close-wakes-a-capacity-wait
  @Test func `close wakes a capacity wait`() async {
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let channel = DescriptorChannel(descriptor: pair.mine, inboundBudget: 1, watching: watcher)
    _ = await channel.bytes()
    await pair.theySay([
      1,
      2,
    ])
    #expect(await watcher.until(DescriptorChannel.queuedKey, is: 1))
    await channel.letGo()
    #expect(await channel.readerHasStopped)
  }

  // @use-case:end wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.close-wakes-a-capacity-wait

  // @use-case:wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.reader-stays-paused-above-low-water-then-resumes-through-readiness
  @Test func `reader stays paused above low water then resumes through readiness`() async {
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let channel = DescriptorChannel(descriptor: pair.mine, inboundBudget: 8, watching: watcher)
    let stream = await channel.bytes()
    for count in 1 ... 8 {
      await pair.theySay([
        65,
      ])
      #expect(await watcher.until(DescriptorChannel.queuedKey, is: count))
    }
    #expect(await watcher.until(DescriptorChannel.pausedKey, is: 1), "paused at high water")
    await pair.theySay([
      66,
    ])
    var iterator = stream.makeAsyncIterator()
    for _ in 0 ..< 3 {
      _ = await iterator.next()
    }
    // Drained to five, still above low water: the reader has not been let go
    // of, which is read off the pause itself rather than slept through.
    #expect(watcher.latest(DescriptorChannel.pausedKey) == 1, "still paused above low water")
    #expect(await channel.queuedByteCount == 5)
    _ = await iterator.next()
    #expect(await watcher.until(DescriptorChannel.queuedKey, is: 5), "resumed at low water")
    #expect(
      watcher.history(of: DescriptorChannel.queuedKey) == Array(1 ... 8) + [7, 6, 5, 4, 5],
      "and the queue never rose until it had drained to four",
    )
    _ = shutdown(pair.theirs, SHUT_WR)
    var tail: [UInt8] = []
    while let bytes = await iterator.next() {
      tail += bytes
    }
    #expect(tail == [
      65,
      65,
      65,
      65,
      66,
    ])
    await channel.letGo()
  }

  // @use-case:end wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.reader-stays-paused-above-low-water-then-resumes-through-readiness

  // @use-case:wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.eof-at-the-byte-boundary-is-lossless
  @Test(arguments: [
    -1,
    0,
    1,
  ])
  func `EOF at the byte boundary is lossless`(_ delta: Int) async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, inboundBudget: 8)
    let stream = await channel.bytes()
    await pair.theySay(Array(repeating: 65, count: 8 + delta))
    _ = shutdown(pair.theirs, SHUT_WR)
    var count = 0
    for await bytes in stream {
      count += bytes.count
    }
    #expect(count == 8 + delta)
    #expect(await channel.peakQueuedByteCount <= 8)
    await channel.letGo()
  }
  // @use-case:end wire.framing.raw-bytes-pause-at-the-water-marks#unit-tests.eof-at-the-byte-boundary-is-lossless
}
