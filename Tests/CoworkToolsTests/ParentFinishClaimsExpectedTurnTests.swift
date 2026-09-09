import CoworkDaemon
import CoworkToolKit

//: @use-case:tools.finish.parent_finish_claims_expected_turn
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.finish.parent_finish_claims_expected_turn")
struct ParentFinishClaimsExpectedTurnTests {
  @Test func claims() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.conversation(ConversationJournal()))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_finish" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "expected_turn_id": 7,
    ])
    .value["isError"] == false)
    guard case let .conversation(_, _, command) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing finish")
      return
    }
    #expect(command == .finish(expected: 7))
  }

  @Test(arguments: [JSON.integer(0), .integer(-1), .bool(true), .string("latest"), .number(1.5)])
  func `invalid turns never ask`(turn: JSON) async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_finish" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "expected_turn_id": turn,
    ])
    .value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
  }
}

//: @use-case:end tools.finish.parent_finish_claims_expected_turn
