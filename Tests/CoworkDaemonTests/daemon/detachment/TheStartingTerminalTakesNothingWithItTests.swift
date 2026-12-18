import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Closing the terminal that started the daemon must take nothing with it. The
/// provable form of that is an ORDER: nothing the daemon ever holds is started
/// before it has left the session it was started in, so there is never a worker
/// in that terminal's session to take.
@Suite("daemon.detachment.the-starting-terminal-takes-nothing-with-it", .timeLimit(.minutes(1)))
struct TheStartingTerminalTakesNothingWithItTests {
  // @use-case:daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.setsid-refusal-is-a-startup-failure-before-admission
  @Test func `setsid refusal is a startup failure before admission`() async throws {
    // setsid(2) refuses a process that already leads its process group, and
    // that refusal is what this test needs. Establish it rather than requiring
    // the runner to have supplied it: `swift test` starts a group leader, Xcode
    // and CI start a child of one.
    if getpgrp() != getpid() {
      _ = setpgid(0, 0)
    }
    try #require(getpgrp() == getpid(), "this process must lead its group for setsid to refuse")
    try #require(getsid(0) != getpid(), "a process group leader is not a session leader")
    let stage = try DaemonStage()
    let rig = DaemonRig(
      stage: stage,
      detaching: Detacher(leavingFor: FileManager.default.currentDirectoryPath),
    )
    let (task, _) = rig.start()
    if case let .refused(message, status) = await task.value {
      #expect(message.contains("session"))
      #expect(status != 0)
    } else {
      Issue.record("setsid EPERM must refuse startup")
    }
    #expect(await stage.journal.noted("list") == false, "no adoption after failed detach")
    await rig.stop(task)
  }

  // @use-case:end daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.setsid-refusal-is-a-startup-failure-before-admission

  // @use-case:daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.nothing-the-daemon-holds-was-started-before-it-left-the-starting-session
  @Test func `nothing the daemon holds was started before it left the starting session`()
    async throws
  {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    #expect(await stage.daemon.attachments.liveCount == 1)
    await session.ask(.start(stage.request(2), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.attachments.liveCount == 2)

    #expect(await stage.journal.before("detach", "list"), "the inherited one")
    #expect(await stage.journal.before("detach", "accept"), "and every session's")
    await stage.stop(running)
  }

  // @use-case:end daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.nothing-the-daemon-holds-was-started-before-it-left-the-starting-session

  // @use-case:daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.a-session-hanging-up-is-not-the-daemon-going-away
  @Test func `a session hanging up is not the daemon going away`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.attachments.liveCount == 1)

    await session.hangUp()

    // The daemon lets the session go before it closes the connection.
    try #require(await session.until { $0.closes == 1 })
    #expect(await stage.daemon.attachments.liveCount == 1, "the work is still the daemon's")
    #expect(running.isCancelled == false)
    #expect(await stage.stillRunning().count == 1)
    await stage.stop(running)
  }

  // @use-case:end daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.a-session-hanging-up-is-not-the-daemon-going-away

  // @use-case:daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.a-daemon-that-cannot-detach-says-so-and-never-serves-anybody
  @Test func `a daemon that cannot detach says so and never serves anybody`() async throws {
    let refusing = MockRecordingDetacher(
      refusing: .couldNotSayWhoIsServing(path: "/nowhere/cowork.pid", reason: "no such directory"),
    )
    let stage = try DaemonStage(detaching: refusing)

    let departure = await stage.daemon.run()

    guard case let .refused(message, status) = departure else {
      Issue.record("a daemon nothing can address must not serve: \(departure)")
      return
    }
    #expect(message.contains("/nowhere/cowork.pid"))
    #expect(message.contains("no such directory"))
    #expect(status != 0)
    #expect(await stage.journal.noted("accept") == false)
  }
  // @use-case:end daemon.detachment.the-starting-terminal-takes-nothing-with-it#unit-tests.a-daemon-that-cannot-detach-says-so-and-never-serves-anybody
}
