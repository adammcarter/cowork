import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A caller reads cowork's own ending rather than the failure cowork's own
/// signal would otherwise have produced. All the endings, then all the signals:
/// a worker that wedges on the way out must not leave the ones behind it
/// unclaimed.
@Suite("daemon.departure.every-ending-is-durable-before-any-signal")
struct EveryEndingIsDurableBeforeAnySignalTests {
  // @use-case:daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.no-worker-is-signalled-before-its-own-ending-is-written
  @Test func `no worker is signalled before its own ending is written`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    for number in 1 ... 3 {
      await session.ask(.start(stage.request(number), row: "c"))
    }
    #expect(await eventually { await stage.daemon.attachments.liveCount == 3 })

    #expect(await stage.stop(running) == .stopped)

    for number in 1 ... 3 {
      let id = DaemonStage.id(number).value
      #expect(await stage.journal.before("end \(id)", "signal \(id)"), "dispatch \(number)")
    }
  }

  // @use-case:end daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.no-worker-is-signalled-before-its-own-ending-is-written

  // @use-case:daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.every-ending-is-written-before-any-worker-is-signalled-at-all
  @Test func `every ending is written before any worker is signalled at all`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    for number in 1 ... 3 {
      await session.ask(.start(stage.request(number), row: "c"))
    }
    #expect(await eventually { await stage.daemon.attachments.liveCount == 3 })

    #expect(await stage.stop(running) == .stopped)

    // The FIRST time each is claimed and the first time each is signalled. A
    // signalled worker settles itself afterwards and offers a second ending,
    // which the store refuses; that is a later entry and not this rule.
    let entries = await stage.journal.entries
    let claimed = (1 ... 3).compactMap { entries.firstIndex(of: "end \(DaemonStage.id($0).value)") }
    let signalled = (1 ... 3)
      .compactMap { entries.firstIndex(of: "signal \(DaemonStage.id($0).value)") }
    #expect(claimed.count == 3)
    #expect(signalled.count == 3)
    #expect((claimed.max() ?? 0) < (signalled.min() ?? 0), "all claimed, then all signalled")
  }

  // @use-case:end daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.every-ending-is-written-before-any-worker-is-signalled-at-all

  // @use-case:daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.the-ending-a-reader-finds-is-cowork-s-own-naming-the-stop
  @Test func `the ending a reader finds is cowork's own, naming the stop`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })

    #expect(await stage.stop(running) == .stopped)

    let ending = try await stage.records.read(DaemonStage.id(1))?.ending
    #expect(ending?.state == .cancelled)
    #expect(ending?.reason == "cowork was stopped")
    #expect(ending?.exitStatus == nil, "not the signal's answer")
  }

  // @use-case:end daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.the-ending-a-reader-finds-is-cowork-s-own-naming-the-stop

  // @use-case:daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.a-worker-that-had-already-ended-keeps-its-first-ending
  @Test func `a worker that had already ended keeps its first ending`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    await session.ask(.start(stage.request(2), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 2 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await stage.finish(0)
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    let first = try await stage.records.read(DaemonStage.id(1))?.ending

    #expect(await stage.stop(running) == .stopped)

    #expect(try await stage.records.read(DaemonStage.id(1))?.ending == first)
    #expect(try await stage.records.read(DaemonStage.id(2))?.ending?.reason
      == "cowork was stopped")
  }
  // @use-case:end daemon.departure.every-ending-is-durable-before-any-signal#unit-tests.a-worker-that-had-already-ended-keeps-its-first-ending
}
