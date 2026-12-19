import Darwin
import Testing
import TestSupport
@testable import CoworkTransport

@Suite("wire.stress.stalled-socket-consumers-bound-retained-bytes", .timeLimit(.minutes(1)))
struct StalledSocketConsumersBoundRetainedBytesTests {
  // @use-case:wire.stress.stalled-socket-consumers-bound-retained-bytes#unit-tests.kernel-send-stops-while-retained-bytes-plateau
  @Test(.soak, arguments: [
    4096,
    1_048_576,
  ])
  func `kernel send stops while retained bytes plateau`(_ limit: Int) async {
    let pair = SocketPair()
    let watcher = MockCountWatcher()
    let channel = DescriptorChannel(descriptor: pair.mine, inboundBudget: limit, watching: watcher)
    let stream = await channel.bytes()
    let chunk = Array(repeating: UInt8(65), count: 4096)
    // Readiness drives the finite prefix to completion; an attempt-count loop
    // can run out before the reader is scheduled under the full stress suite.
    await pair.theySay(Array(repeating: 65, count: limit))
    var sent = limit
    #expect(await watcher.until(DescriptorChannel.queuedKey, is: limit))
    // Held at its budget: from here only a consumer could let the reader read
    // again, and nothing consumes until the drain below, so what the queue
    // holds after the flood is settled rather than raced.
    #expect(
      await watcher.until(DescriptorChannel.pausedKey, is: 1),
      "the reader holds at its budget",
    )
    // The read that reaches the high water mark may free kernel room after
    // the flood's last EAGAIN. Fill that final room after observing the bound.
    while true {
      let count = chunk.withUnsafeBytes { Darwin.write(pair.theirs, $0.baseAddress, $0.count) }
      guard count > 0 else { break }
      sent += count
    }
    let plateau = sent
    // The kernel refuses more, and the channel holds no more than its budget.
    // That it never held more at any moment is the peak, read after the drain;
    // that nothing was lost while it held is the drained count.
    let refused = chunk.withUnsafeBytes { Darwin.write(pair.theirs, $0.baseAddress, $0.count) }
    #expect(refused == -1)
    #expect(errno == EAGAIN || errno == EWOULDBLOCK)
    #expect(await channel.queuedByteCount == limit)
    _ = shutdown(pair.theirs, SHUT_WR)
    var received = 0
    for await chunk in stream {
      received += chunk.count
    }
    #expect(received == plateau)
    #expect(await channel.peakQueuedByteCount == limit)
    let peak = await channel.peakQueuedByteCount
    print("transport-measurement budget=\(limit) peak=\(peak)"
      + " sent-before-block=\(sent) drained=\(received)")
    await channel.letGo()
  }
  // @use-case:end wire.stress.stalled-socket-consumers-bound-retained-bytes#unit-tests.kernel-send-stops-while-retained-bytes-plateau
}
