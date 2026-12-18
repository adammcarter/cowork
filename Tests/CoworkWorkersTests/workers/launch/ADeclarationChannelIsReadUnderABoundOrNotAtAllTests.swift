import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all")
struct ADeclarationChannelIsReadUnderABoundOrNotAtAllTests {
  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-small-well-formed-declaration-is-read-for-its-own-turn
  @Test func `a small well formed declaration is read for its own turn`() async throws {
    let stage = try Stage()
    try stage.write(#"{"token":"t","turn":1,"outcome":"succeeded"}"# + "\n")
    let journal = try FileTurnJournal(path: stage.path, token: "t")
    #expect(try await journal.result(turn: 1) == SessionTurnResult(turn: 1, succeeded: true))
    #expect(try await journal.result(turn: 2) == nil)
  }

  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-small-well-formed-declaration-is-read-for-its-own-turn

  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-link-is-never-followed-and-is-refused-by-name
  @Test func `a link is never followed and is refused by name`() throws {
    let stage = try Stage(materialize: false)
    let elsewhere = stage.root.url.appending(path: "elsewhere.jsonl")
    try Data(repeating: 65, count: 16).write(to: elsewhere)
    try FileManager.default.createSymbolicLink(
      atPath: stage.path,
      withDestinationPath: elsewhere
        .path,
    )
    #expect(throws: SessionDriverFailure.journalUnavailable) {
      _ = try FileTurnJournal(path: stage.path, token: "t")
    }
  }

  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-link-is-never-followed-and-is-refused-by-name

  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-path-that-would-block-on-open-never-holds-the-run
  @Test func `a path that would block on open never holds the run`() throws {
    let stage = try Stage(materialize: false)
    #expect(mkfifo(stage.path, 0o600) == 0)
    #expect(throws: SessionDriverFailure.journalUnavailable) {
      _ = try FileTurnJournal(path: stage.path, token: "t")
    }
  }

  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-path-that-would-block-on-open-never-holds-the-run

  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-file-past-the-declared-maximum-is-refused-by-name
  @Test func `a file past the declared maximum is refused by name`() async throws {
    let stage = try Stage()
    let journal = try FileTurnJournal(path: stage.path, token: "t")
    try stage.write(String(repeating: "a", count: SessionWire.bound + 1))
    await #expect(throws: SessionDriverFailure.journalOversized) {
      _ = try await journal.result(turn: 1)
    }
  }

  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-file-past-the-declared-maximum-is-refused-by-name

  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-declaration-nobody-wrote-is-absence-not-a-refusal
  @Test func `a declaration nobody wrote is absence, not a refusal`() async throws {
    let stage = try Stage()
    let journal = try FileTurnJournal(path: stage.path, token: "t")
    #expect(try await journal.result(turn: 1) == nil)
  }

  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-declaration-nobody-wrote-is-absence-not-a-refusal

  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-wrong-token-is-not-this-dispatch-s-declaration
  @Test func `a wrong token is not this dispatch's declaration`() async throws {
    let stage = try Stage()
    try stage.write(#"{"token":"other","turn":1,"outcome":"succeeded"}"# + "\n")
    let journal = try FileTurnJournal(path: stage.path, token: "t")
    #expect(try await journal.result(turn: 1) == nil)
  }

  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.a-wrong-token-is-not-this-dispatch-s-declaration

  // @use-case:workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.replacing-the-path-after-the-open-changes-nothing
  @Test func `replacing the path after the open changes nothing`() async throws {
    let stage = try Stage()
    let journal = try FileTurnJournal(path: stage.path, token: "t")
    try stage.write(#"{"token":"t","turn":1,"outcome":"failed"}"# + "\n")
    let planted = stage.root.url.appending(path: "planted.jsonl")
    try Data((#"{"token":"t","turn":1,"outcome":"succeeded"}"# + "\n").utf8).write(to: planted)
    try FileManager.default.removeItem(atPath: stage.path)
    try FileManager.default.moveItem(at: planted, to: URL(filePath: stage.path))
    #expect(try await journal.result(turn: 1) == SessionTurnResult(turn: 1, succeeded: false))
  }
  // @use-case:end workers.launch.a-declaration-channel-is-read-under-a-bound-or-not-at-all#unit-tests.replacing-the-path-after-the-open-changes-nothing
}

private extension ADeclarationChannelIsReadUnderABoundOrNotAtAllTests {
  struct Stage {
    let root: TemporaryRoot
    let path: String

    init(materialize: Bool = true) throws {
      root = try TemporaryRoot()
      path = root.url.appending(path: "journal.jsonl").path(percentEncoded: false)
      if materialize {
        FileManager.default.createFile(
          atPath: path,
          contents: Data(),
          attributes: [.posixPermissions: 0o600],
        )
      }
    }

    func write(_ text: String) throws {
      let handle = try FileHandle(forWritingTo: URL(filePath: path))
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: Data(text.utf8))
    }
  }
}
