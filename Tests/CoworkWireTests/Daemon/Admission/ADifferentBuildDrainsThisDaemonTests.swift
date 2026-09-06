//: @use-case:daemon.admission.a_different_build_drains_this_daemon
import Testing
import TestSupport
@testable import CoworkWire

/// A different build means this daemon is the old one — but only ONE different
/// build is a new install: the one now sitting at this daemon's own path. Any
/// other is a stray. Measured 2026-09-03 on the build this replaces: two debug
/// builds run from worktrees against the machine's configuration retired the
/// installed daemon under three hour-long workers, and every other session on
/// the machine waited behind them.
@Suite("daemon.admission.a_different_build_drains_this_daemon")
struct ADifferentBuildDrainsThisDaemonTests {
  @Test func `a different build at the daemon's own path retires it and frees the way in`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })

    let session = await stage.attach(stage.hello(build: "sha-the-new-install"))
    #expect(await eventually { await session.greeting != nil })

    #expect(await session.greeting
      == .retiring(reason: "a newer cowork is installed and this one has nothing left to finish"))
    #expect(await stage.daemon.attachments.retiring == "a newer cowork is installed")
    #expect(await stage.acceptor.releases == 1, "let go now, not when the last worker finishes")
    await stage.stop(running)
  }

  @Test func `the session is told what is left to finish`() async throws {
    let stage = try DaemonStage()
    for number in 1 ... 3 {
      try await stage.records.create(stage.leftRunning(number))
    }
    let running = stage.start()
    #expect(await eventually { await stage.daemon.attachments.liveCount == 3 })

    let session = await stage.attach(stage.hello(build: "sha-the-new-install"))
    #expect(await eventually { await session.greeting != nil })

    #expect(await session.greeting == .retiring(
      reason: "a newer cowork is installed; this one is finishing 3 dispatches before it goes",
    ))
    await stage.stop(running)
  }

  @Test func `a different build from anywhere else is a stray and is refused by name`()
    async throws
  {
    let stage = try DaemonStage()
    for number in 1 ... 3 {
      try await stage.records.create(stage.leftRunning(number))
    }
    let running = stage.start()
    #expect(await eventually { await stage.daemon.attachments.liveCount == 3 })

    let session = await stage.attach(stage.hello(
      build: "sha-a-worktree-build", executablePath: "/Users/someone/repos/cowork/.build/cowork",
    ))
    #expect(await eventually { await session.greeting != nil })

    guard case let .refused(message, status) = await session.greeting else {
      Issue.record("a stray build must not retire the machine's daemon")
      return
    }
    #expect(message.contains("/Users/someone/repos/cowork/.build/cowork"))
    #expect(message.contains(DaemonStage.ownPath))
    #expect(status == 78)
    #expect(await stage.daemon.attachments.retiring == nil, "the daemon is not retired")
    #expect(await stage.acceptor.releases == 0, "and it still serves everybody else")
    await stage.stop(running)
  }

  @Test func `a build that will not say where it lives is a stray too`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(
      stage.hello(build: "sha-unknown", executablePath: nil),
    )
    #expect(await eventually { await session.greeting != nil })

    guard case let .refused(message, _) = await session.greeting else {
      Issue.record("a build that names no path must not retire anything")
      return
    }
    #expect(message.contains("an unknown path"))
    #expect(await stage.daemon.attachments.retiring == nil)
    await stage.stop(running)
  }
}

//: @use-case:end daemon.admission.a_different_build_drains_this_daemon
