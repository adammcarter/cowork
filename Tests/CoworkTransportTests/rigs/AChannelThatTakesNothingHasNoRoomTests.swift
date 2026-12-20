import Testing
import TestSupport

/// MemoryChannel stands in for a socket whose far end decides how much it
/// takes. One that takes at most nothing is a far end with no room, so a write
/// that found no room must wait there; a wait that returned at once let a
/// write push again and again on one thread without ever suspending, and on a
/// three-thread pool that held a thread the test needed to make room.
@Suite("a memory channel that takes nothing has no room", .timeLimit(.minutes(1)))
struct AChannelThatTakesNothingHasNoRoomTests {
  @Test func `a wait after a push that took nothing waits until room is made`() async throws {
    let channel = MemoryChannel(room: .atMost(0))
    let executor = ManualTaskExecutor()
    let retried = Task(executorPreference: executor) {
      let first = try channel.push([7][...])
      await channel.waitForRoom()
      return try first + channel.push([7][...])
    }

    executor.runUntilIdle()
    #expect(channel.waitingForRoom == 1, "a push that took nothing is still waiting for room")

    channel.makeRoom(.atMost(4))
    executor.runUntilIdle()
    let took = try await retried.value
    #expect(took == 1, "the push after room was made took the byte")
  }
}
