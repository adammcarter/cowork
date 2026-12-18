import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("daemon.drivers.last-attachment-cancels-attached-workers", .timeLimit(.minutes(1)))
struct LastAttachmentCancelsAttachedWorkersTests {
  // @use-case:daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.final-hangup-cancels
  @Test func `final hangup cancels`() async throws {
    let attachments = Attachments(clock: ManualClock())
    // A dial nobody turns: the worker lingers until it is stopped.
    let stage = LaunchStage(script: .init(lingers: .seconds(60)), clock: ManualClock())
    let handle = try await stage.launch()
    await attachments.take(HeldDispatch(
      id: stage.id,
      session: "session",
      handle: handle,
      attached: true,
    ))
    // The detach joins the worker's stop, and the stop decides the ending first.
    await attachments.detach("session")
    #expect(await stage.records.read(stage.id)?.ending?.reason == "session detached")
    await handle.cancel()
  }

  // @use-case:end daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.final-hangup-cancels

  // @use-case:daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.only-final-connection-ends-only-attached-work
  @Test func `only final connection ends only attached work`() async throws {
    let attachments = Attachments(clock: ManualClock())
    let fixture = try DaemonStage()
    let hello = fixture.hello(session: "session")
    await attachments.attach(hello)
    await attachments.attach(hello)
    let attached = MockControlledLaunch(id: DaemonStage.id(1))
    let detached = MockControlledLaunch(id: DaemonStage.id(2))
    let foreign = MockControlledLaunch(id: DaemonStage.id(3))
    await attachments.take(HeldDispatch(
      id: attached.id,
      session: "session",
      handle: attached,
      attached: true,
    ))
    await attachments.take(HeldDispatch(
      id: detached.id,
      session: "session",
      handle: detached,
      attached: false,
    ))
    await attachments.take(HeldDispatch(id: foreign.id, session: "other", handle: foreign))
    await attachments.detach("session")
    #expect(await !attached.cancelled)
    await attachments.detach("session")
    #expect(await attached.cancelled)
    #expect(await !detached.cancelled)
    #expect(await !foreign.cancelled)
  }

  // @use-case:end daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.only-final-connection-ends-only-attached-work

  // @use-case:daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.pending-launch-cannot-escape-by-reconnecting
  @Test func `pending launch cannot escape by reconnecting`() async throws {
    let attachments = Attachments(clock: ManualClock())
    let fixture = try DaemonStage()
    let hello = fixture.hello(session: "session")
    await attachments.attach(hello)
    let handle = MockControlledLaunch(id: DaemonStage.id(4))
    #expect(await attachments.reserve(handle.id, session: "session") == nil)
    await attachments.detach("session")
    await attachments.attach(hello)
    await attachments.launched(HeldDispatch(
      id: handle.id,
      session: "session",
      handle: handle,
      attached: true,
    ))
    #expect(await handle.cancelled)
  }

  // @use-case:end daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.pending-launch-cannot-escape-by-reconnecting

  // @use-case:daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.a-labelled-final-hangup-cancels-once-the-grace-runs-out
  @Test func `a labelled final hangup cancels once the grace runs out`() async throws {
    let clock = ManualClock()
    let attachments = Attachments(clock: clock)
    // The worker lingers on a dial of its own, so the grace is alone on this one.
    let stage = LaunchStage(script: .init(lingers: .seconds(60)), clock: ManualClock())
    let handle = try await stage.launch()
    let hello = try DaemonStage().hello(session: nil, lineage: "conversation-1")
    await attachments.attach(hello)
    await attachments.take(HeldDispatch(
      id: stage.id,
      session: "conversation-1",
      handle: handle,
      attached: true,
    ))

    await attachments.detach("conversation-1")
    await clock.parked(atLeast: 1)
    #expect(await stage.records.read(stage.id)?.ending == nil, "still running in the grace")

    clock.advance(by: .seconds(30))
    #expect(await stage.records.until { $0.read(stage.id)?.ending != nil })
    #expect(await stage.records.read(stage.id)?.ending?.reason == "session detached")
    await handle.cancel()
  }

  // @use-case:end daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.a-labelled-final-hangup-cancels-once-the-grace-runs-out

  // @use-case:daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.independent-hangups
  @Test(.soak) func `independent hangups`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 40 {
        group.addTask { try await `only final connection ends only attached work`() }
      }
      try await group.waitForAll()
    }
  }
  // @use-case:end daemon.drivers.last-attachment-cancels-attached-workers#unit-tests.independent-hangups
}
