import CoworkContract
import CoworkDaemon
import CoworkMCP
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.stdin.a-report-survives-the-harness-hanging-up", .timeLimit(.minutes(1)))
struct AReportSurvivesTheHarnessHangingUpTests {
  // @use-case:conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-report-posted-before-the-hang-up-still-lands
  @Test
  func `a report posted before the hang up still lands`() async throws {
    let rig = WorkerRig()
    var settled = ConversationJournal()
    settled.phase = .closing
    await rig.daemon.setResult(.conversation(settled))

    await rig.sendCall("finish", id: 2, arguments: [
      "outcome": "succeeded", "summary": "Done", "deliverables": [],
    ])
    rig.hangUpInput()
    await rig.ended()

    #expect(await rig.daemon.recordedAsks.contains { ask in
      if case .declare = ask {
        true
      } else {
        false
      }
    })
    let reply = try #require(rig.messages.first { $0["id"] == 2 })
    #expect(reply["result"]["structuredContent"]["declared"] == true)
  }

  // @use-case:end conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-report-posted-before-the-hang-up-still-lands

  // @use-case:conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-call-waiting-on-a-person-gives-up-on-the-hang-up
  @Test func `a call waiting on a person gives up on the hang up`() async {
    let clock = ManualClock()
    let rig = WorkerRig(clock: clock)
    var outstanding = ConversationJournal()
    outstanding.questions = [QuestionExchange(number: 1, text: "Which way?")]
    await rig.daemon.setResult(.conversation(outstanding))

    await rig.sendCall("ask_parent", id: 1, arguments: ["question": "Which way?"])
    #expect(await rig.daemon.until { $0.recordedAsks.count >= 2 })
    rig.hangUpInput()
    // The waiting call looks again every quarter second on the rig's dial,
    // turned only while it is parked there, until the session has ended.
    #expect(await ticking(clock, by: .milliseconds(250)) {
      await rig.ended()
      return !Task.isCancelled
    })

    #expect(rig.messages.contains { $0["id"] == 1 })
  }

  // @use-case:end conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.a-call-waiting-on-a-person-gives-up-on-the-hang-up

  // @use-case:conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.an-ordinary-session-still-cancels-its-calls
  @Test func `an ordinary session still cancels its calls`() async {
    let rig = ToolsRig()
    await rig.daemon.holdStatus()
    await rig.sendCall("dispatch_status", id: 1, arguments: ["id": JSON.string(ToolsRig.id)])
    #expect(await rig.daemon.until { $0.statusCount == 1 })
    await rig.close()
    #expect(await rig.daemon.closes == 1)
    #expect(rig.messages.isEmpty)
  }
  // @use-case:end conversations.stdin.a-report-survives-the-harness-hanging-up#unit-tests.an-ordinary-session-still-cancels-its-calls
}
