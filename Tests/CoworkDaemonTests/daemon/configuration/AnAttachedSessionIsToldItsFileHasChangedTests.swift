import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A session is built from the file as it was when it attached, and stays so.
/// An edit made after that waits for a reconnect — and the session is told,
/// on its answers, rather than left wondering why nothing changed.
@Suite(
  "daemon.configuration.an-attached-session-is-told-its-file-has-changed",
  .timeLimit(.minutes(1)),
)
struct AnAttachedSessionIsToldItsFileHasChangedTests {
  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-session-attached-before-a-loading-edit-is-told-and-one-after-is-not
  @Test
  func `a session attached before a loading edit is told, and one attached after is not`(
  ) async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let before = await stage.attach(stage.hello(session: "s_before"))
    await before.greeted()

    await stage.configuration.edit(to: "digest-two")
    let after = await stage.attach(stage.hello(session: "s_after", pid: 901))
    await after.greeted()

    #expect(await Self.standing(of: before) == .stale)
    #expect(await Self.standing(of: after) == .current)
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-session-attached-before-a-loading-edit-is-told-and-one-after-is-not

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.its-workers-are-still-built-from-the-file-it-attached-under
  @Test func `its workers are still built from the file it attached under`() async throws {
    let stage = try DaemonStage(
      configuration: [
        .loads(MockScriptedConfiguration.oneRow()),
        .loads(MockScriptedConfiguration.oneRow()),
      ],
      afterwards: .loads(MockScriptedConfiguration.oneRow(named: "d")),
    )
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await stage.configuration.edit(to: "digest-two")

    #expect(await Self.standing(of: session) == .stale)
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.lastGood.current?.clis["c"] != nil)
    #expect(await stage.daemon.lastGood.current?.clis["d"] == nil)
    await stage.stop(running)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.its-workers-are-still-built-from-the-file-it-attached-under

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.same-bytes-or-an-edit-put-back-earn-no-note
  @Test func `same bytes, or an edit put back, earn no note`() async {
    let file = MockEditableConfiguration(bytes: "one")
    let onDisk = ConfigurationOnDisk(reading: file)

    await file.edit(to: "one")
    #expect(await onDisk.standing(against: "digest-of-one") == .current)

    await file.edit(to: "two")
    #expect(await onDisk.standing(against: "digest-of-one") == .stale)
    await file.edit(to: "one")
    #expect(await onDisk.standing(against: "digest-of-one") == .current)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.same-bytes-or-an-edit-put-back-earn-no-note

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-file-that-will-not-load-earns-no-stale-note
  @Test func `a file that will not load earns no stale note`() async {
    let file = MockEditableConfiguration(bytes: "one")
    let onDisk = ConfigurationOnDisk(reading: file)

    await file.edit(to: "[cli.say", loads: false)

    #expect(await onDisk.standing(against: "digest-of-one") == .unloadable)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-file-that-will-not-load-earns-no-stale-note

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-session-under-the-last-good-is-told-once-the-file-is-mended
  @Test
  func `a session served the last good is told stale once the file is mended to another`(
  ) async throws {
    let file = MockEditableConfiguration(bytes: "one")
    let lastGood = LastGood(reading: file, failures: MemoryFailureReporter())
    let onDisk = ConfigurationOnDisk(reading: file)
    try await lastGood.establish()

    await file.edit(to: "[cli.say", loads: false)
    let (read, builtFrom) = await lastGood.rereadFingerprinted()
    guard case .keptLastGood = read else {
      Issue.record("a file that will not load keeps the last good")
      return
    }
    #expect(builtFrom == "digest-of-one")
    #expect(await onDisk.standing(against: builtFrom) == .unloadable)

    await file.edit(to: "three")
    #expect(await onDisk.standing(against: builtFrom) == .stale)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-session-under-the-last-good-is-told-once-the-file-is-mended

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.an-untouched-file-is-neither-digested-nor-loaded-again
  @Test(arguments: [1, 2, 50])
  func `an untouched file is neither digested nor loaded again`(asks: Int) async {
    let file = MockEditableConfiguration(bytes: "one")
    let onDisk = ConfigurationOnDisk(reading: file)

    for _ in 0 ..< asks {
      #expect(await onDisk.standing(against: "digest-of-one") == .current)
    }

    #expect(await file.digests == 1)
    #expect(await file.reads == 0)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.an-untouched-file-is-neither-digested-nor-loaded-again

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.an-edit-is-loaded-once-per-distinct-content
  @Test func `an edit is digested once when it moves and loaded once per distinct content`(
  ) async {
    let file = MockEditableConfiguration(bytes: "one")
    let onDisk = ConfigurationOnDisk(reading: file)
    _ = await onDisk.standing(against: "digest-of-one")

    await file.edit(to: "two")
    for _ in 0 ..< 20 {
      #expect(await onDisk.standing(against: "digest-of-one") == .stale)
    }
    #expect(await file.digests == 2)
    #expect(await file.reads == 1)

    // The same bytes again under a new stamp: digested, never loaded twice.
    await file.edit(to: "two")
    #expect(await onDisk.standing(against: "digest-of-one") == .stale)
    #expect(await file.digests == 3)
    #expect(await file.reads == 1)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.an-edit-is-loaded-once-per-distinct-content
  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.sessions-asking-together-share-one-look
  @Test func `sessions asking together after an edit share one digest and one load`() async {
    let file = MockEditableConfiguration(bytes: "one")
    let onDisk = ConfigurationOnDisk(reading: file)
    _ = await onDisk.standing(against: "digest-of-one")
    await file.edit(to: "two")

    let standings = await withTaskGroup(of: ConfigurationStanding.self) { group in
      for _ in 0 ..< 20 {
        group.addTask { await onDisk.standing(against: "digest-of-one") }
      }
      return await group.reduce(into: []) { $0.append($1) }
    }

    #expect(standings == Array(repeating: .stale, count: 20))
    #expect(await file.digests == 2)
    #expect(await file.reads == 1)

    // Back and forth between two edits: each content is loaded once.
    await file.edit(to: "three")
    _ = await onDisk.standing(against: "digest-of-one")
    await file.edit(to: "two")
    _ = await onDisk.standing(against: "digest-of-one")
    #expect(await file.reads == 2)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.sessions-asking-together-share-one-look

  // @use-case:daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-real-file-is-stamped-and-looked-at-by-its-bytes
  @Test func `a real file is stamped by the filesystem and looked at by its bytes`() async throws {
    let root = try TemporaryRoot()
    let path = root.url.appending(path: "config.toml").path(percentEncoded: false)
    try Self.text("one").write(toFile: path, atomically: true, encoding: .utf8)
    let file = ConfigurationFile(at: path)
    let onDisk = ConfigurationOnDisk(reading: file)
    let builtFrom = await file.digest()

    let stamped = try #require(await file.stamp())
    #expect(await file.stamp() == stamped)
    #expect(await onDisk.standing(against: builtFrom) == .current)

    try Self.text("three").write(toFile: path, atomically: true, encoding: .utf8)
    #expect(await file.stamp() != stamped)
    #expect(await onDisk.standing(against: builtFrom) == .stale)

    try Self.text("one").write(toFile: path, atomically: true, encoding: .utf8)
    #expect(await onDisk.standing(against: builtFrom) == .current)

    try FileManager.default.removeItem(atPath: path)
    #expect(await file.stamp() == nil)
    #expect(await onDisk.standing(against: builtFrom) == .unknown)
  }

  // @use-case:end daemon.configuration.an-attached-session-is-told-its-file-has-changed#unit-tests.a-real-file-is-stamped-and-looked-at-by-its-bytes
}

private extension AnAttachedSessionIsToldItsFileHasChangedTests {
  /// A configuration that loads, `word` written into it as a comment.
  static func text(_ word: String) -> String {
    """
    # \(word)
    schema = 1

    [cli.say]
    executable = "/bin/sh"
    args = ["{task}"]
    task_delivery = "argv"
    output = "raw"
    verdict = "exit_code"
    approval = "auto"
    """
  }

  /// What the daemon answers this session's standing ask.
  static func standing(of session: MemorySession) async -> ConfigurationStanding? {
    let request = "standing-" + String(Int.random(in: 0 ..< Int.max))
    await session.ask(.configurationStanding(request: request))
    guard case let .configurationStanding(standing)? = await session.answer(for: request)?.result
    else { return nil }
    return standing
  }
}
