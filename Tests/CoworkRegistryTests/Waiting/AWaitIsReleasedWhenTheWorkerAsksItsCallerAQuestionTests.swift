import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

//: @use-case:registry.waiting.a_wait_is_released_when_the_worker_asks_its_caller_a_question
@testable import CoworkDaemon

/// A worker that has stopped to ask its caller something is still `running` — it
/// holds its process and its context — so nothing about the record says anything
/// is wrong, and a wait that trusted the record alone would sleep to its ceiling
/// on work that was never going to move. The child waits for the parent and the
/// parent waits for the child: the deadlock with one extra step.
@Suite("registry.waiting.a_wait_is_released_when_the_worker_asks_its_caller_a_question")
struct AWaitIsReleasedWhenTheWorkerAsksItsCallerAQuestionTests {
  @Test(arguments: [
    false,
    true,
  ])
  func `daemon resumes and releases both turns`(_ codex: Bool) async throws {
    let root = try TemporaryRoot()
    let row = ResumeTurnShell.row(root: root.url.path(), codex: codex)
    let stage = try DaemonStage(afterwards: .loads(MockScriptedConfiguration.oneRow(row)))
    let rig = DaemonRig(stage: stage, launchers: LauncherFactory(
      records: stage.records,
      output: stage.output,
      spawner: ProcessSpawner(),
      coworkExecutable: "/unused",
      identifying: MockStatedProcessIdentity(nil),
    ))
    let (task, _) = rig.start()
    let session = await rig.attach()
    let id = DaemonStage.id(1)
    await session.ask(.startCorrelated(
      request: "start",
      launch: LaunchRequest(
        id: id,
        intent: "interactive regression",
        origin: Origin(session: "s_one"),
        invocation: InvocationRequest(task: "first", workspace: root.url.path()),
        conversation: .streamJSON,
      ),
      row: "c",
    ))
    _ = await session.answer(for: "start")
    for turn in 1 ... 2 {
      try await checkTurn(turn, session: session, stage: stage, root: root, waits: rig.daemon.waits)
    }
    await rig.stop(task)
  }

  @Test func `turn notification releases a suspended question lookup`() async throws {
    let records = MemoryRecordStore()
    let id = WaitStage.mint()
    try await records.create(WaitStage.record(id))
    _ = try await records.converse(id, .begin)
    let questions = MockHeldQuestions()
    let waits = Waits(records: records, questions: questions)
    let pending = Task { await waits.wait(for: id, bound: .seconds(60)) }
    #expect(await eventually { await questions.isHolding })
    _ = try await records.converse(id, .awaitTurn(1))
    await waits.awaitingInput(id, turn: 1)
    #expect(await pending.value == .awaitingInput(turn: 1))
    #expect(await waits.parkedCount == 0)
    await questions.release()
    _ = try await records.converse(id, .reply(expected: 1, text: "next"))
    await waits.awaitingInput(id, turn: 1)
    #expect(await waits.wait(for: id, bound: .zero) == .boundElapsed(after: .zero, waitsRunOut: 1))
  }

  @Test(.soak) func `many turn waiters release independently`() async throws {
    let stage = WaitStage()
    let id = await stage.started()
    let other = await stage.started(seed: 2)
    _ = try await stage.records.converse(id, .begin)
    await withTaskGroup(of: Waited.self) { group in
      for _ in 0 ..< 100 {
        group.addTask { await stage.waits.wait(for: id, bound: .seconds(60)) }
      }
      #expect(await eventually { await stage.waits.parkedCount == 100 })
      await stage.waits.awaitingInput(other, turn: 1)
      #expect(await stage.waits.parkedCount == 100)
      _ = try? await stage.records.converse(id, .awaitTurn(1))
      await stage.waits.awaitingInput(id, turn: 1)
      for await result in group {
        #expect(result == .awaitingInput(turn: 1))
      }
    }
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    #expect(await stage.waits.wait(for: id, bound: .zero)
      == .ended(stage.ending(.succeeded, exitStatus: 0)))
  }

  @Test func `a question outstanding before the wait begins answers it at once`() async {
    let stage = WaitStage()
    let id = await stage.started()
    let question = Question(number: 1, text: "Which branch should I land on?")
    await stage.questions.ask(question, of: id)

    #expect(await stage.waits.wait(for: id, bound: .seconds(3600))
      == .askedItsCaller(question))
    #expect(await stage.waits.parkedCount == 0)
    #expect(stage.clock.sleeping == 0, "a question outstanding turns no clock")
  }

  @Test func `a question arriving while a wait is parked releases it at once`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    let question = Question(number: 2, text: "Shall I force-push?")
    await stage.waits.asked(id, question)
    #expect(await waited == .askedItsCaller(question))
    #expect(await stage.waits.parkedCount == 0)
  }

  @Test func `the answer is not an ending and nothing is written`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.questions.ask(Question(number: 1, text: "?"), of: id)

    let waited = await stage.waits.wait(for: id, bound: .zero)
    if case .ended = waited {
      Issue.record("a worker with a question outstanding has not ended")
    }
    let record = await stage.records.read(id)
    #expect(record?.ending == nil, "asking a question ends nothing")
  }

  @Test func `a dispatch with no question outstanding waits as it always did`() async {
    let stage = WaitStage()
    let id = await stage.started()
    async let waited = stage.waits.wait(for: id, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    guard case .ended = await waited else {
      Issue.record("no question means the ending is what releases it")
      return
    }
  }

  @Test func `a question on one dispatch releases no waiter on another`() async {
    let stage = WaitStage()
    let mine = await stage.started(seed: 1)
    let theirs = await stage.started(seed: 2)
    async let waited = stage.waits.wait(for: theirs, bound: .seconds(3600))
    #expect(await eventually { await stage.waits.parkedCount == 1 })

    await stage.waits.asked(mine, Question(number: 1, text: "not yours"))
    #expect(await stage.waits.parkedCount == 1)

    await stage.settle(theirs, stage.ending(.succeeded, exitStatus: 0))
    _ = await waited
  }

  @Test func `an ending wins over a question, because an ending is final`() async {
    let stage = WaitStage()
    let id = await stage.started()
    await stage.settle(id, stage.ending(.succeeded, exitStatus: 0))
    await stage.questions.ask(Question(number: 1, text: "too late"), of: id)

    guard case .ended = await stage.waits.wait(for: id, bound: .zero) else {
      Issue.record("a dispatch that has ended answers with its ending, question or no question")
      return
    }
  }
}

private extension AWaitIsReleasedWhenTheWorkerAsksItsCallerAQuestionTests {
  func checkTurn(
    _ turn: Int,
    session: MemorySession,
    stage: DaemonStage,
    root: TemporaryRoot,
    waits: Waits,
  ) async throws {
    let id = DaemonStage.id(1)
    let request = "wait-\(turn)"
    await session.ask(.wait(request: request, id: id.value, milliseconds: 60000))
    #expect(await eventually { await waits.parkedCount == 1 })
    try Data().write(to: root.url.appending(path: "release-\(turn)"))
    let answer = await session.answer(for: request)
    if case let .waited(outcome) = answer?.result {
      #expect(outcome == .awaitingInput(turn: turn))
      let bytes = try JSONEncoder().encode(RegistryResult.waited(outcome))
      if case let .waited(decoded) = try JSONDecoder().decode(RegistryResult.self, from: bytes) {
        #expect(decoded == outcome)
      } else {
        Issue.record("Wire lost the wait outcome")
      }
    } else {
      Issue.record("Turn completion did not release daemon wait")
    }
    #expect(try await stage.records.read(id)?.conversation?.turn == turn)
    await session.ask(.wait(request: "now-\(turn)", id: id.value, milliseconds: 0))
    if case let .waited(outcome) = await session.answer(for: "now-\(turn)")?.result {
      #expect(outcome == .awaitingInput(turn: turn))
    } else {
      Issue.record("Awaiting turn did not answer immediately")
    }
    // The transcript is the worker's own bytes, so each turn's answer is in
    // there inside the frame that carried it, not on its own.
    let transcript = await String(
      decoding: stage.output.read(.stdout, of: id).bytes, as: UTF8.self,
    )
    #expect(transcript.contains("READY"))
    #expect(transcript.contains("APPLE") == (turn == 2))
    // What it used to be: the extracted answers alone, joined by a newline.
    #expect(transcript != (turn == 1 ? "READY" : "READY\nAPPLE"))
    await session.ask(.conversation(
      request: "advance-\(turn)",
      id: id,
      command: turn == 1 ? .reply(expected: 1, text: "next") : .finish(expected: 2),
    ))
    _ = await session.answer(for: "advance-\(turn)")
  }
}

//: @use-case:end registry.waiting.a_wait_is_released_when_the_worker_asks_its_caller_a_question
