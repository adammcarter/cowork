import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// The daemon has no way to observe who is calling, and that is the point: its
/// own pid, working directory and environment are the daemon's, and a record
/// stamped from them would say every dispatch on the machine came from one
/// place.
@Suite("daemon.admission.a-record-is-stamped-with-what-the-session-said")
struct ARecordIsStampedWithWhatTheSessionSaidTests {
  // @use-case:daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.two-sessions-with-different-lineage-each-get-their-own
  @Test func `two sessions with different lineage each get their own`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let one = await stage.attach(stage.hello(session: "s_one", pid: 111))
    let other = await stage.attach(stage.hello(session: "s_other", pid: 222))
    #expect(await eventually { await other.greeting != nil })

    await one.ask(.start(stage.request(1), row: "c"))
    await other.ask(.start(stage.request(2), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 2 })
    // Admission reserves before the launcher writes; a live count is not a record barrier.
    #expect(await eventually {
      let first = try? await stage.origin(of: 1)
      let second = try? await stage.origin(of: 2)
      return first != nil && second != nil
    })

    #expect(try await stage.origin(of: 1)?.session == "s_one")
    #expect(try await stage.origin(of: 2)?.session == "s_other")
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.two-sessions-with-different-lineage-each-get-their-own

  // @use-case:daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.an-origin-the-session-states-for-itself-is-replaced-by-the-daemon-s
  @Test func `an origin the session states for itself is replaced by the daemon's`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: "s_one"))
    #expect(await eventually { await session.greeting != nil })

    await session.ask(.start(
      stage.request(1, origin: Origin(session: "s_other", host: "a lie")), row: "c",
    ))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    #expect(await eventually { await (try? stage.origin(of: 1)) != nil })

    #expect(try await stage.origin(of: 1)?.session == "s_one")
    #expect(try await stage.origin(of: 1)?.host == nil)
    #expect(
      await stage.daemon.attachments.live(for: "s_other").isEmpty,
      "a session cannot file work under another session's name",
    )
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.an-origin-the-session-states-for-itself-is-replaced-by-the-daemon-s

  // @use-case:daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.a-session-stating-no-lineage-is-filed-under-its-own-process-not-the-daemon-s
  @Test func `a session stating no lineage is filed under its own process, not the daemon's`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: nil, pid: 4242))
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    #expect(await eventually { await (try? stage.origin(of: 1)) != nil })

    #expect(try await stage.origin(of: 1)?.session == "pid-4242")
    #expect(try await stage.origin(of: 1)?.session
      != "pid-\(ProcessInfo.processInfo.processIdentifier)")
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.a-session-stating-no-lineage-is-filed-under-its-own-process-not-the-daemon-s

  // @use-case:daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.a-worker-whose-ask-names-no-workspace-runs-where-the-session-is
  @Test func `a worker whose ask names no workspace runs where the session is`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(at: "/work/theirs"))
    #expect(await eventually { await session.greeting != nil })

    await session.ask(.start(stage.request(1, workspace: nil), row: "c"))
    #expect(await eventually { await stage.spawner.specs.count == 1 })

    #expect(await stage.spawner.specs[0].workingDirectory == "/work/theirs")
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.a-worker-whose-ask-names-no-workspace-runs-where-the-session-is

  // @use-case:daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.a-workspace-the-ask-does-name-is-left-alone
  @Test func `a workspace the ask does name is left alone`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(at: "/work/theirs"))
    #expect(await eventually { await session.greeting != nil })

    await session.ask(.start(stage.request(1, workspace: "/granted"), row: "c"))
    #expect(await eventually { await stage.spawner.specs.count == 1 })

    #expect(await stage.spawner.specs[0].workingDirectory == "/granted")
    await stage.stop(running)
  }
  // @use-case:end daemon.admission.a-record-is-stamped-with-what-the-session-said#unit-tests.a-workspace-the-ask-does-name-is-left-alone
}

// MARK: - Helpers

private extension DaemonStage {
  func origin(of number: Int) async throws -> Origin? {
    try await records.read(DaemonStage.id(number))?.origin
  }
}
