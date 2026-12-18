import CoworkFailures
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A host polls a task it was handed until the task says it ended. The note of
/// what that task watches is kept beside the records, so a daemon that restarts
/// in between still knows what the host is asking about.
@Suite("daemon.tasks.a-task-note-survives-a-daemon-restart")
struct ATaskNoteSurvivesADaemonRestartTests {
  // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-noted-task-reads-back-after-the-daemon-restarts
  @Test func `a noted task reads back after the daemon restarts`() async throws {
    let kept = try TemporaryRoot()
    let memory = MemoryRecordStore()
    let first = try DaemonStage(over: memory, taskNotes: FileTaskNoteStore(root: kept.url))
    let (running, session) = try await Self.serving(first)

    let noted = try #require(try await Self.note(Self.asking(
      .noteTask(request: "n1", task: Self.task, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )))
    #expect(noted.progress == .working)
    #expect(noted.session == "s_one")
    await first.finish(0)
    #expect(await eventually { await memory.read(DaemonStage.id(1))?.completion != nil })
    await first.stop(running)

    let second = try DaemonStage(over: memory, taskNotes: FileTaskNoteStore(root: kept.url))
    let again = second.start()
    let back = await second.attach(second.hello(session: "s_two", pid: 901))
    #expect(await eventually { await back.greeting != nil })
    let read = try #require(try await Self.note(Self.asking(
      .readTask(request: "r1", task: Self.task),
      on: back,
    )))
    await second.stop(again)

    #expect(read.dispatch == DaemonStage.id(1))
    #expect(read.watch == .launch)
    #expect(read.session == "s_one", "filed under the session it was made for")
    guard case .completed(.ended) = read.progress else {
      Issue.record("a task whose worker ended reads completed: \(read.progress)")
      return
    }
    let path = kept.url.appending(path: "tasks/\(Self.task)/note.json").path
    let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
    #expect(mode == 0o600, "owner-only, like a record")
  }

  // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-noted-task-reads-back-after-the-daemon-restarts

  // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.noting-a-task-twice-keeps-one-note
  @Test func `noting a task twice keeps one note, and it cannot become another watch`(
  ) async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)

    let first = try await Self.asking(
      .noteTask(request: "n1", task: Self.task, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )
    let same = try await Self.asking(
      .noteTask(request: "n2", task: Self.task, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )
    let moved = try await Self.asking(
      .noteTask(request: "n3", task: Self.task, dispatch: DaemonStage.id(1), watch: .reply),
      on: session,
    )
    await stage.stop(running)

    #expect(Self.note(first) != nil)
    #expect(Self.note(first) == Self.note(same))
    #expect(Self.refusal(moved) == "task.already_noted")
  }

  // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.noting-a-task-twice-keeps-one-note

  // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-spelling-that-is-not-a-task-id-is-refused-by-name
  @Test(arguments: [
    ("too short", "abc"),
    ("a dispatch id", DaemonStage.id(1).value),
    ("a path", "../../../../etc/passwd-and-more"),
    ("too long", String(repeating: "a", count: 129)),
  ])
  func `a spelling that is not a task id is refused by name`(
    _ what: String,
    spelling: String,
  ) async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)

    let noted = try await Self.asking(
      .noteTask(request: "n1", task: spelling, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )
    let read = try await Self.asking(.readTask(request: "r1", task: spelling), on: session)
    await stage.stop(running)

    #expect(Self.refusal(noted) == "task.malformed_id", "\(what)")
    #expect(Self.refusal(read) == "task.malformed_id", "\(what)")
  }

  // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-spelling-that-is-not-a-task-id-is-refused-by-name

  // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-task-for-a-dispatch-not-on-record-is-not-noted
  @Test func `a task for a dispatch not on record is not noted`() async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)

    let noted = try await Self.asking(
      .noteTask(request: "n1", task: Self.task, dispatch: DaemonStage.id(9), watch: .wait),
      on: session,
    )
    await stage.stop(running)

    #expect(Self.refusal(noted) == "task.no_such_dispatch")
    #expect(try await stage.taskNotes.read(#require(TaskID(Self.task))) == nil)
  }

  // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-task-for-a-dispatch-not-on-record-is-not-noted

  // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-note-beside-the-records-leaves-them-reading-as-before
  @Test func `a note beside the records leaves them reading as before`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    try await records.create(Record(
      id: DaemonStage.id(1),
      backend: "c",
      intent: "kept",
      origin: Origin(session: "s_one"),
      startedAt: Date(timeIntervalSince1970: 0),
    ))

    _ = try await FileTaskNoteStore(root: root.url).note(TaskNote(
      task: #require(TaskID(Self.task)),
      dispatch: DaemonStage.id(1),
      watch: .launch,
      session: "s_one",
      createdAt: Date(timeIntervalSince1970: 0),
    ))
    let inventory = try await records.inventory()

    #expect(inventory.records.map(\.id) == [DaemonStage.id(1)])
    #expect(inventory.refusals.isEmpty)
  }

  // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.a-note-beside-the-records-leaves-them-reading-as-before

  // @use-case:daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.the-task-asks-cross-the-socket-by-name
  @Test(arguments: [
    SessionAsk.noteTask(request: "n", task: "t", dispatch: DaemonStage.id(1), watch: .reply),
    .noteTask(
      request: "n",
      task: "t",
      dispatch: DaemonStage.id(1),
      watch: .reply,
      start: WatchStart(question: 1, turn: 2),
    ),
    .readTask(request: "r", task: "t"),
    .endTask(request: "e", task: "t", progress: .cancelled),
    .endTask(request: "e", task: "t", progress: .completed(.awaitingInput(turn: 2))),
  ])
  func `the task asks cross the socket by name`(_ ask: SessionAsk) throws {
    let line = try WireCoder().encode(ask)

    let admitted = try RegistryShape.prepare(Data(line))
    let heard = try WireCoder().decode(
      SessionAsk.self,
      from: String(decoding: admitted, as: UTF8.self),
    )

    #expect(RegistryInput.request(heard) == RegistryInput.request(ask))
    if case let .noteTask(_, _, _, _, start) = ask {
      guard case let .noteTask(_, _, _, _, heardStart) = heard else {
        Issue.record("a note ask is heard as a note ask")
        return
      }
      #expect(heardStart == start, "where the watch starts crosses with it")
    }
  }
  // @use-case:end daemon.tasks.a-task-note-survives-a-daemon-restart#unit-tests.the-task-asks-cross-the-socket-by-name
}

private extension ATaskNoteSurvivesADaemonRestartTests {
  static let task = "Zm9yLXRoZS1ob3N0LXRhc2s"

  /// Asks once on an attached session and answers what came back.
  static func asking(_ ask: SessionAsk, on session: MemorySession) async throws -> RegistryResult {
    let request = try #require(RegistryInput.request(ask))
    await session.ask(ask)
    #expect(await eventually { await session.answer(for: request) != nil })
    return try #require(await session.answer(for: request)).result
  }

  static func note(_ result: RegistryResult) -> TaskNote? {
    guard case let .taskNote(note) = result else { return nil }
    return note
  }

  static func refusal(_ result: RegistryResult) -> String? {
    guard case let .failed(said) = result else { return nil }
    return said.word.text
  }

  /// A daemon serving one attached session that has started one worker.
  static func serving(
    _ stage: DaemonStage,
  ) async throws -> (Task<Departure, Never>, MemorySession) {
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    return (running, session)
  }
}
