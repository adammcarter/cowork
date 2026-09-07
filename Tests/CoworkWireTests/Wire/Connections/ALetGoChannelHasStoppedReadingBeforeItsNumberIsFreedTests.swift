//: @use-case:wire.connections.a_let_go_channel_has_stopped_reading_before_its_number_is_freed
import Testing
import TestSupport
@testable import CoworkWire

/// A descriptor number that is closed is a number the kernel hands out again,
/// and it hands it to the very next connection. A reader still inside `read`
/// on that number then takes the new connection's first bytes: measured
/// 2026-09-06 as a hello that arrived short and lines that never arrived. So
/// letting go waits for the reader to stop, and only then closes.
@Suite("wire.connections.a_let_go_channel_has_stopped_reading_before_its_number_is_freed")
struct ALetGoChannelHasStoppedReadingBeforeItsNumberIsFreedTests {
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
      await !pair.sawTheirEnd(gone: pair.theirs, within: 0.2),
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

//: @use-case:end wire.connections.a_let_go_channel_has_stopped_reading_before_its_number_is_freed
