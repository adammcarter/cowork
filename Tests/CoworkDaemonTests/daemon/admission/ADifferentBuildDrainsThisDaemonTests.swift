import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A different build means this daemon is the old one — but only ONE different
/// build is a new install: the one now sitting at this daemon's own path. Any
/// other is a stray. Measured 2026-09-03 on the build this replaces: two debug
/// builds run from worktrees against the machine's configuration retired the
/// installed daemon under three hour-long workers, and every other session on
/// the machine waited behind them.
@Suite("daemon.admission.a-different-build-drains-this-daemon")
struct ADifferentBuildDrainsThisDaemonTests {
  // @use-case:daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-claimed-installed-path-cannot-retire-without-matching-changed-bytes
  @Test(arguments: ["unchanged", "mismatched", "missing", "unknown", "directory"])
  func `a claimed installed path cannot retire without matching changed bytes`(
    _ scenario: String,
  ) async throws {
    let root = try TemporaryRoot()
    let binary = root.url.appending(path: "cowork")
    let candidate = root.url.appending(path: "candidate")
    try Data("running binary".utf8).write(to: binary)
    try Data("claimed binary".utf8).write(to: candidate)
    let build = ExecutableDigest().build(of: binary.path())
    let claimed = scenario == "unknown" ? ExecutableDigest.unknown
      : ExecutableDigest().build(of: candidate.path())
    let stage = try DaemonStage(build: build, executablePath: binary.path())
    let task = stage.start()
    #expect(await eventually { await stage.journal.noted("accept") })
    if scenario == "mismatched" {
      try Data("another installed binary".utf8).write(to: binary)
    } else if ["missing", "unknown", "directory"].contains(scenario) {
      try FileManager.default.removeItem(at: binary)
      if scenario == "directory" {
        try FileManager.default.createDirectory(at: binary, withIntermediateDirectories: false)
      }
    }
    let session = await stage.attach(stage.hello(build: claimed, executablePath: binary.path()))
    #expect(await eventually { await session.greeting != nil })
    if case let .refused(message, status) = await session.greeting {
      #expect(!message.contains(binary.path()), "never disclose the serving pathname")
      #expect(status == 78)
    } else {
      Issue.record("string equality is not evidence of a new install")
    }
    #expect(await stage.daemon.attachments.retiring == nil)
    #expect(await stage.acceptor.releases == 0)
    await stage.stop(task)
  }

  // @use-case:end daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-claimed-installed-path-cannot-retire-without-matching-changed-bytes

  // @use-case:daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-different-build-at-the-daemon-s-own-path-retires-it-and-frees-the-way-in
  @Test func `a different build at the daemon's own path retires it and frees the way in`()
    async throws
  {
    let stage =
      try DaemonStage(naming: MockNamedBuilds([DaemonStage.ownPath: "sha-the-new-install"]))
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

  // @use-case:end daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-different-build-at-the-daemon-s-own-path-retires-it-and-frees-the-way-in

  // @use-case:daemon.admission.a-different-build-drains-this-daemon#unit-tests.the-session-is-told-what-is-left-to-finish
  @Test func `the session is told what is left to finish`() async throws {
    let stage =
      try DaemonStage(naming: MockNamedBuilds([DaemonStage.ownPath: "sha-the-new-install"]))
    let inherited = try await InheritedWorkers(
      (1 ... 3).map { stage.leftRunning($0) },
      records: stage.records,
    )
    defer { Task { await inherited.stop() } }
    let running = stage.start()
    #expect(await eventually { await stage.daemon.attachments.liveCount == 3 })

    let session = await stage.attach(stage.hello(build: "sha-the-new-install"))
    #expect(await eventually { await session.greeting != nil })

    #expect(await session.greeting == .retiring(
      reason: "a newer cowork is installed; this one is finishing 3 dispatches before it goes",
    ))
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-different-build-drains-this-daemon#unit-tests.the-session-is-told-what-is-left-to-finish

  // @use-case:daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-different-build-from-anywhere-else-is-a-stray-and-is-refused-by-name
  @Test func `a different build from anywhere else is a stray and is refused by name`()
    async throws
  {
    let stage = try DaemonStage()
    let inherited = try await InheritedWorkers(
      (1 ... 3).map { stage.leftRunning($0) },
      records: stage.records,
    )
    defer { Task { await inherited.stop() } }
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
    #expect(!message.contains(DaemonStage.ownPath))
    #expect(status == 78)
    #expect(await stage.daemon.attachments.retiring == nil, "the daemon is not retired")
    #expect(await stage.acceptor.releases == 0, "and it still serves everybody else")
    await stage.stop(running)
  }

  // @use-case:end daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-different-build-from-anywhere-else-is-a-stray-and-is-refused-by-name

  // @use-case:daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-build-that-will-not-say-where-it-lives-is-a-stray-too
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
  // @use-case:end daemon.admission.a-different-build-drains-this-daemon#unit-tests.a-build-that-will-not-say-where-it-lives-is-a-stray-too
}
