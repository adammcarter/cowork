import Foundation
import Synchronization
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Waiting for room on a socket is a BLOCKING wait, and doing it inside a task
/// spends one of the cooperative pool's handful of threads for as long as the
/// far end is slow. At seven sessions that is the whole machine — which is why
/// the serialisation is a queue rather than an actor.
@Suite("wire.writes.waiting-for-room-never-blocks-the-pool", .timeLimit(.minutes(1)))
struct WaitingForRoomNeverBlocksThePoolTests {
  // @use-case:wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.every-push-and-every-wait-happens-inside-the-serialiser
  @Test func `every push and every wait happens inside the serialiser`() async throws {
    let journal = WireJournal()
    let channel = MemoryChannel(room: .atMost(8), journal: journal)
    let wire = ConnectionWire(
      over: channel, through: MockJournalledSerialiser(journal: journal),
    )

    try await wire.send(Array("a message that needs several pushes".utf8))

    #expect(
      journal.always(
        ["channel.push", "channel.wait"],
        between: MockJournalledSerialiser.begins,
        and: MockJournalledSerialiser.ends,
      ),
      "nothing blocking ever runs on the calling task",
    )
  }

  // @use-case:end wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.every-push-and-every-wait-happens-inside-the-serialiser

  // @use-case:wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.a-wait-for-room-happens-inside-the-serialiser-too
  @Test func `a wait for room happens inside the serialiser too`() async throws {
    let journal = WireJournal()
    let channel = MemoryChannel(room: .none, journal: journal)
    let wire = ConnectionWire(
      over: channel, through: MockJournalledSerialiser(journal: journal),
    )

    async let sent: Void = wire.send(Array("waiting".utf8))
    #expect(await channel.until { $0.waitedForRoom > 0 })
    channel.makeRoom()
    try await sent

    #expect(journal.entries.contains("channel.wait"))
    #expect(
      journal.always(
        ["channel.wait"],
        between: MockJournalledSerialiser.begins,
        and: MockJournalledSerialiser.ends,
      ),
    )
  }

  // @use-case:end wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.a-wait-for-room-happens-inside-the-serialiser-too

  // @use-case:wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.while-many-connections-wait-for-room-unrelated-work-still-runs
  @Test func `while many connections wait for room, unrelated work still runs`() async {
    let stuck = (1 ... 12).map { _ in MemoryChannel(room: .none) }
    let sending = Task {
      await withTaskGroup(of: Void.self) { senders in
        for channel in stuck {
          senders.addTask { try? await ConnectionWire(over: channel).send(Array("held".utf8)) }
        }
      }
    }
    #expect(await allWaiting(stuck), "all twelve are stuck")

    let unrelated = Task { (1 ... 1000).reduce(0) { count, _ in count + 1 } }
    #expect(await unrelated.value == 1000, "other work runs while every connection waits")

    for channel in stuck {
      channel.makeRoom()
    }
    await sending.value
    #expect(stuck.allSatisfy { $0.lines == ["held"] })
  }

  // @use-case:end wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.while-many-connections-wait-for-room-unrelated-work-still-runs

  // @use-case:wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.a-hundred-writers-waiting-for-room-cost-no-threads
  @Test func `a hundred writers waiting for room cost no threads`() async {
    let before = ThreadCount.current
    let stuck = (1 ... 100).map { _ in MemoryChannel(room: .none) }
    let sending = Task {
      await withTaskGroup(of: Void.self) { senders in
        for channel in stuck {
          senders.addTask { try? await ConnectionWire(over: channel).send(Array("held".utf8)) }
        }
      }
    }
    #expect(await allWaiting(stuck), "all hundred are waiting")
    let during = ThreadCount.current

    for channel in stuck {
      channel.makeRoom()
    }
    await sending.value

    /// The design this replaces spent one thread PER connection — a hundred here.
    /// Fewer than half of that is a different design; a few, from suites running
    /// alongside, is noise.
    #expect(during - before < 50, "\(during - before) threads for a hundred waiting writers")
  }

  // @use-case:end wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.a-hundred-writers-waiting-for-room-cost-no-threads

  // @use-case:wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.the-real-serialiser-never-runs-two-pieces-of-work-at-once
  @Test func `the real serialiser never runs two pieces of work at once`() async {
    let turns = WriteTurns()
    let busy = Overlaps()

    await withTaskGroup(of: Void.self) { claiming in
      for _ in 1 ... 50 {
        claiming.addTask {
          _ = await turns.inOrder {
            busy.enter()
            await Task.yield()
            busy.leave()
            return nil
          }
        }
      }
    }

    #expect(busy.overlaps == 0, "one at a time, in the order claimed")
    #expect(busy.entries == 50)
  }

  // @use-case:end wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.the-real-serialiser-never-runs-two-pieces-of-work-at-once

  // @use-case:wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.the-turn-is-held-across-a-suspension-inside-the-work
  @Test func `the turn is held across a suspension inside the work`() async {
    let turns = WriteTurns()
    let journal = WireJournal()

    await withTaskGroup(of: Void.self) { claiming in
      for number in 1 ... 3 {
        claiming.addTask {
          _ = await turns.inOrder {
            journal.note("begin \(number)")
            await Task.yield()
            journal.note("end \(number)")
            return nil
          }
        }
      }
    }

    let entries = journal.entries
    for number in 1 ... 3 {
      let begin = entries.firstIndex(of: "begin \(number)") ?? -1
      let end = entries.firstIndex(of: "end \(number)") ?? -1
      #expect(end == begin + 1, "nothing began while \(number) was suspended mid-write")
    }
  }
  // @use-case:end wire.writes.waiting-for-room-never-blocks-the-pool#unit-tests.the-turn-is-held-across-a-suspension-inside-the-work
}

// MARK: - Helpers

private extension WaitingForRoomNeverBlocksThePoolTests {
  /// Whether every one of these channels has been waited on for room, each
  /// awaited in turn: a count that only grows stays where it was found.
  func allWaiting(_ channels: [MemoryChannel]) async -> Bool {
    for channel in channels {
      guard await channel.until({ $0.waitedForRoom > 0 }) else { return false }
    }
    return true
  }

  /// Counts any moment two pieces of work were inside the serialiser at once.
  final class Overlaps: Sendable {
    private struct Count {
      var inside = 0
      var overlaps = 0
      var entries = 0
    }

    private let count = Mutex(Count())

    var overlaps: Int {
      count.withLock { $0.overlaps }
    }

    var entries: Int {
      count.withLock { $0.entries }
    }

    func enter() {
      count.withLock {
        $0.inside += 1
        $0.entries += 1
        if $0.inside > 1 {
          $0.overlaps += 1
        }
      }
    }

    func leave() {
      count.withLock { $0.inside -= 1 }
    }
  }
}
