import CoworkDaemon

//: @use-case:tools.resume.resume_uses_follow_up
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.resume.resume_uses_follow_up")
struct ResumeUsesFollowUpTests {
  @Test func follows() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.followedUp(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "owner")
      .first { $0.name == "dispatch_resume" })
    #expect(await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "task": "Continue",
      "intent": "Finish work",
    ]).value["isError"] == false)
    guard case let .followUp(_, predecessor, launch) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing followUp")
      return
    }
    #expect(predecessor == ToolsRig.record.id)
    #expect(launch.id != predecessor)
    #expect(launch.invocation.task == "Continue")
  }

  @Test func `running predecessor is not restarted`() async throws {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(ToolsRig.record)
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_resume" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "task": "Next",
      "intent": "Continue work",
    ])
    #expect(result.value["isError"] == true)
    #expect(result.value["content"][0]["text"].string?.contains("predecessorRunning") == true)
    #expect(try await rig.stage.records.read(ToolsRig.record.id)?.ending == nil)
    await rig.close()
  }
}

//: @use-case:end tools.resume.resume_uses_follow_up
