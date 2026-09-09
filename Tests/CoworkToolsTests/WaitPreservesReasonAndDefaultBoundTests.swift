import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

//: @use-case:tools.waiting.wait_preserves_reason_and_default_bound
import CoworkTools
import CoworkTransport
import Testing
import TestSupport

@Suite("tools.waiting.wait_preserves_reason_and_default_bound")
struct WaitPreservesReasonAndDefaultBoundTests {
  @Test(arguments: [JSON.null, JSON.integer(0), JSON.number(0.125)])
  func bounds(value: JSON) async {
    let rig = ToolsRig()
    var args: [String: JSON] = ["id": JSON.string(ToolsRig.id)]
    if value != .null {
      args["timeout_seconds"] = value
    }
    let response = await rig.call("dispatch_wait", arguments: .object(args))
    #expect(response["result"]["structuredContent"]["wait"]["reason"] == "bound_elapsed")
    let expected: Int64 = value == .null ? 60000 : (value == 0 ? 0 : 125)
    #expect(await rig.daemon.milliseconds == [expected])
    await rig.close()
  }

  @Test(arguments: [JSON.integer(-1), JSON.number(1e30), JSON.string("60"), JSON.bool(true)])
  func `bad bounds`(value: JSON) async {
    let rig = ToolsRig()
    #expect(await rig.call(
      "dispatch_wait",
      arguments: ["id": JSON.string(ToolsRig.id), "timeout_seconds": value],
    )["result"]["isError"] == true)
    #expect(await rig.daemon.askNames.isEmpty)
    await rig.close()
  }

  @Test func `every wait outcome has its own meaning`() async {
    let daemon = MemoryToolDaemon()
    let handler = readTools(daemon: daemon, session: "session-one")
      .first { $0.name == "dispatch_wait" }
    let ending = Ending(state: .failed, at: ToolsRig.record.startedAt, exitStatus: 3)
    let outcomes: [Waited] = [
      .ended(ending), .askedItsCaller(Question(number: 7, text: "Which option?")),
      .gaveUp, .badBound(.seconds(-1)), .noSuchDispatch(ToolsRig.record.id),
      .recordUnreadable(.unreadable(ToolsRig.record.id, "damaged")),
      .settlementFault(.persisted("not durable")),
    ]
    for outcome in outcomes {
      await daemon.setWaitResult(outcome)
      let result = await handler?.call(arguments: ["id": .string(ToolsRig.id)])
      switch outcome {
      case .ended: #expect(result?.value["structuredContent"]["wait"]["state"] == "failed")
      case .askedItsCaller: #expect(result?
          .value["structuredContent"]["wait"]["question"]["number"] == 7)
      default: #expect(result?.value["isError"] == true)
      }
    }
  }
}

//: @use-case:end tools.waiting.wait_preserves_reason_and_default_bound
