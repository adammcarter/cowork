//: @use-case:wire.connections.an_unfinished_hello_has_a_deadline
import Testing
import TestSupport
@testable import CoworkWire

@Suite("wire.connections.an_unfinished_hello_has_a_deadline")
struct AnUnfinishedHelloHasADeadlineTests {
  @Test(arguments: [false, true])
  func `silence and a partial first line expire after thirty seconds`(partial: Bool) async {
    let channel = MemoryChannel()
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock)
    let result = Observed<AttachRefusal>()
    let hello = Task {
      do throws(AttachRefusal) { _ = try await session.hello() } catch { await result.put(error) }
    }
    #expect(await eventually(within: .milliseconds(250)) { clock.sleeping > 0 })
    clock.advance(by: .seconds(15))
    if partial {
      channel.arrive(Array("{\"processID\":".utf8))
    }
    clock.advance(by: .seconds(15))
    #expect(await eventually(within: .milliseconds(250)) { channel.releases == 1 })
    #expect(await eventually(within: .milliseconds(250)) { await result.value != nil })
    await session.close()
    await hello.value
  }

  @Test func `a complete hello cancels its deadline`() async throws {
    let channel = MemoryChannel()
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock)
    try channel.arrive(StatedHello.line(StatedHello.says()))
    _ = try await session.hello()
    clock.advance(by: .seconds(31))
    #expect(channel.releases == 0)
    await session.close()
  }
}

//: @use-case:end wire.connections.an_unfinished_hello_has_a_deadline
