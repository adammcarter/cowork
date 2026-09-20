//: @use-case:wire.connections.a_let_go_channel_has_stopped_reading_before_its_number_is_freed
import Synchronization
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A descriptor number that is closed is a number the kernel hands out again,
/// and it hands it to the very next connection. A reader still inside `read`
/// on that number then takes the new connection's first bytes: measured
/// 2026-09-06 as a hello that arrived short and lines that never arrived. So
/// letting go waits for the reader to stop, and only then closes.
@Suite("wire.connections.a_let_go_channel_has_stopped_reading_before_its_number_is_freed")
struct ALetGoChannelHasStoppedReadingBeforeItsNumberIsFreedTests {
  @Test func `each overlapping letGo waits until the reader has left`() async {
    for _ in 0 ..< 100 {
      let pair = SocketPair()
      let channel = DescriptorChannel(descriptor: pair.mine)
      _ = await channel.bytes()
      await withTaskGroup(of: Void.self) { group in
        for _ in 0 ..< 2 {
          group.addTask {
            await channel.letGo()
            #expect(await channel.readerHasStopped)
          }
        }
      }
    }
  }

  @Test func `each overlapping session close waits for the underlying release`() async {
    let channel = HeldRelease()
    let session = SocketSession(over: channel)
    let first = Task { await session.close() }
    #expect(await eventually { await channel.started })
    let finished = Mutex(false)
    let second = Task {
      await session.close()
      finished.withLock { $0 = true }
    }
    try? await Task.sleep(for: .milliseconds(40))
    #expect(!finished.withLock { $0 })
    await channel.finish()
    await first.value
    await second.value
    #expect(await channel.releases == 1)
  }

  @Test func `when letting go returns, the reader has stopped`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)
    _ = await channel.bytes()
    #expect(await !channel.readerHasStopped, "a started reader is reading")

    await channel.letGo()

    #expect(await channel.readerHasStopped, "nothing of this channel is still on the descriptor")
  }

  @Test func `a handed-in descriptor is not closed, but its reader still stops`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: false)
    _ = await channel.bytes()

    await channel.letGo()

    #expect(await channel.readerHasStopped)
    #expect(
      await !pair.sawTheirEnd(gone: pair.theirs, within: .milliseconds(200)),
      "and the caller's descriptor is still open",
    )
  }

  @Test func `a channel let go before any reader started has nothing to wait for`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)

    await channel.letGo()

    #expect(await channel.readerHasStopped)
  }

  @Test func `the next connection on the freed number is read by its new owner alone`() async {
    for _ in 1 ... 20 {
      let old = SocketPair()
      let channel = DescriptorChannel(descriptor: old.mine, owning: true)
      old.disown(old.mine)
      _ = await channel.bytes()
      await channel.letGo()

      // The kernel gives the lowest free number: that is the one just closed.
      let new = SocketPair()
      let said = Array("hello, new owner\n".utf8)
      await new.theySay(said)

      #expect(new.everythingWaiting(on: new.mine) == said, "every byte reached its owner")
    }
  }
}

private extension ALetGoChannelHasStoppedReadingBeforeItsNumberIsFreedTests {
  actor HeldRelease: ByteChannel {
    var started = false
    var releases = 0
    private var held: CheckedContinuation<Void, Never>?

    func bytes() -> AsyncStream<[UInt8]> {
      AsyncStream { $0.finish() }
    }

    func push(_ bytes: ArraySlice<UInt8>) throws(WireFault) -> Int {
      bytes.count
    }

    func waitForRoom() async {}
    func letGo() async {
      releases += 1
      await withCheckedContinuation {
        held = $0
        started = true
      }
    }

    func finish() {
      held?.resume()
      held = nil
    }
  }
}

//: @use-case:end wire.connections.a_let_go_channel_has_stopped_reading_before_its_number_is_freed
