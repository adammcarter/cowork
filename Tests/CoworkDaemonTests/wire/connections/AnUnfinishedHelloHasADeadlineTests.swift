import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.connections.an-unfinished-hello-has-a-deadline", .timeLimit(.minutes(1)))
struct AnUnfinishedHelloHasADeadlineTests {
  // @use-case:wire.connections.an-unfinished-hello-has-a-deadline#unit-tests.silence-and-a-partial-first-line-expire-after-thirty-seconds
  @Test(arguments: [false, true])
  func `silence and a partial first line expire after thirty seconds`(partial: Bool) async throws {
    let channel = MemoryChannel()
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock)
    let result = Observed<AttachRefusal>()
    let hello = Task {
      do throws(AttachRefusal) { _ = try await session.hello() } catch { await result.put(error) }
    }
    await clock.parked(atLeast: 1)
    try #require(clock.sleeping > 0)
    clock.advance(by: .seconds(15))
    if partial {
      channel.arrive(Array("{\"processID\":".utf8))
    }
    clock.advance(by: .seconds(15))
    await hello.value
    #expect(channel.releases == 1)
    #expect(await result.value != nil)
    await session.close()
  }

  // @use-case:end wire.connections.an-unfinished-hello-has-a-deadline#unit-tests.silence-and-a-partial-first-line-expire-after-thirty-seconds

  // @use-case:wire.connections.an-unfinished-hello-has-a-deadline#unit-tests.a-complete-hello-cancels-its-deadline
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
  // @use-case:end wire.connections.an-unfinished-hello-has-a-deadline#unit-tests.a-complete-hello-cancels-its-deadline
}
