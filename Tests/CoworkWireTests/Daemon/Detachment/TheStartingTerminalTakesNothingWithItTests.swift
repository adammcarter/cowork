//: @use-case:daemon.detachment.the_starting_terminal_takes_nothing_with_it
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWire

/// Closing the terminal that started the daemon must take nothing with it. The
/// provable form of that is an ORDER: nothing the daemon ever holds is started
/// before it has left the session it was started in, so there is never a worker
/// in that terminal's session to take.
@Suite("daemon.detachment.the_starting_terminal_takes_nothing_with_it")
struct TheStartingTerminalTakesNothingWithItTests {
  @Test func `setsid refusal is a startup failure before admission`() async throws {
    try #require(getpgrp() == getpid(), "this runner already leads its process group")
    try #require(getsid(0) != getpid(), "a process group leader is not a session leader")
    let stage = try DaemonStage()
    let rig = DaemonRig(
      stage: stage,
      detaching: Detacher(leavingFor: FileManager.default.currentDirectoryPath),
    )
    let (task, departed) = rig.start()
    #expect(await eventually(within: .milliseconds(200)) { await departed.hasGone })
    if case let .refused(message, status) = await departed.departure {
      #expect(message.contains("session"))
      #expect(status != 0)
    } else {
      Issue.record("setsid EPERM must refuse startup")
    }
    #expect(await stage.journal.noted("list") == false, "no adoption after failed detach")
    await rig.stop(task)
  }

  @Test func `nothing the daemon holds was started before it left the starting session`()
    async throws
  {
    let stage = try DaemonStage()
    let inherited = try await InheritedWorkers([stage.leftRunning(1)], records: stage.records)
    defer { Task { await inherited.stop() } }
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await session.ask(.start(stage.request(2), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 2 })

    #expect(await stage.journal.before("detach", "list"), "the inherited one")
    #expect(await stage.journal.before("detach", "accept"), "and every session's")
    await stage.stop(running)
  }

  @Test func `a session hanging up is not the daemon going away`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })

    await session.hangUp()

    #expect(await eventually { await session.closes == 1 })
    #expect(await stage.daemon.attachments.liveCount == 1, "the work is still the daemon's")
    #expect(running.isCancelled == false)
    #expect(await stage.stillRunning().count == 1)
    await stage.stop(running)
  }

  @Test func `a daemon that cannot detach says so and never serves anybody`() async throws {
    let refusing = RecordingDetacher(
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
}

//: @use-case:end daemon.detachment.the_starting_terminal_takes_nothing_with_it
