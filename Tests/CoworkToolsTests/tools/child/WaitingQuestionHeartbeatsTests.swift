import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkTools

@Suite("tools.child.waiting-question-heartbeats")
struct WaitingQuestionHeartbeatsTests {
  // @use-case:tools.child.waiting-question-heartbeats#unit-tests.injected-clock-publishes-heartbeat
  @Test(arguments: ["Help", String(repeating: "雪", count: 21845) + "a"])
  func `injected clock publishes heartbeat`(question: String) async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let clock = ManualClock()
    let context = WriteContext(daemon: rig.client, session: "s", worker: ToolsRig.id, clock: clock)
    let waiting = Task { try await AskAnswer.call(
      ReadArguments(["question": .string(question)], schema: AskSchema.value),
      context: context,
    ) }
    #expect(await eventually { clock.sleeping > 0 })
    clock.advance(by: .seconds(14))
    #expect(await eventually { clock.sleeping > 0 })
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?.messages
      .isEmpty == true)
    clock.advance(by: .seconds(1))
    #expect(await eventually {
      await (try? rig.stage.records.read(ToolsRig.record.id))?.conversation?.messages
        .contains(where: { $0.text.contains("waiting") }) == true
    })
    let journal = try #require(try await rig.stage.records.read(ToolsRig.record.id)?.conversation)
    let message = try #require(journal.messages.last?.text)
    #expect(journal.pending?.text == question)
    #expect(message.hasPrefix("Still waiting for answer to question 1: " + question.prefix(4)))
    #expect(message.utf8.count <= 65536)
    if question == "Help" {
      #expect(message == "Still waiting for answer to question 1: Help")
    } else {
      #expect(message.hasSuffix("…[truncated]"))
    }
    waiting.cancel()
    _ = await waiting.result
    await rig.close()
  }

  // @use-case:end tools.child.waiting-question-heartbeats#unit-tests.injected-clock-publishes-heartbeat

  // @use-case:tools.child.waiting-question-heartbeats#unit-tests.restarted-child-context-rejoins-pending-question
  @Test func `restarted child context rejoins pending question`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let original = WriteContext(daemon: rig.client, session: "old", worker: ToolsRig.id)
    let first = try await original.questions.number(
      for: "Choose",
      id: ToolsRig.record.id,
      context: original,
    )
    let restarted = WriteContext(daemon: rig.client, session: "new", worker: ToolsRig.id)
    let second = try await restarted.questions.number(
      for: "Choose",
      id: ToolsRig.record.id,
      context: restarted,
    )
    #expect(first == second)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.conversation?.questions
      .count == 1)
    await rig.close()
  }
  // @use-case:end tools.child.waiting-question-heartbeats#unit-tests.restarted-child-context-rejoins-pending-question
}
