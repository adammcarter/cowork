import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("records.output.a-continuation-into-purged-bytes-ends-honestly")
struct AContinuationIntoPurgedBytesEndsHonestlyTests {
  // @use-case:records.output.a-continuation-into-purged-bytes-ends-honestly#unit-tests.a-continuation-into-a-swept-generation-says-so
  @Test func `a continuation into a swept generation says so`() async throws {
    let rig = try await WriteToolsRig.open()
    let record = ToolsRig.record
    try await rig.stage.records.create(record)
    try await rig.stage.output.append(Data("abcdef".utf8), to: .stdout, of: record.id)
    try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
    try await rig.stage.output.seal(record.id)
    let tool = try #require(writeTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_output" })
    let first = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "max_bytes": 3,
    ])
    let cursor = try #require(first.value["structuredContent"]["cursor"].string)
    #expect(first.value["structuredContent"]["state"] == "available")

    await rig.stage.output.purge(record.id)

    let resumed = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "source": "stdout",
      "cursor": .string(cursor),
    ])
    let fields = resumed.value["structuredContent"]
    #expect(fields["state"] == "purged")
    #expect(fields["purge-reason"] == "generation_deleted")
    #expect(fields["byte-count"] == 0)
    #expect(fields["content"].string?.isEmpty == true)
    #expect(fields["cursor"] == nil, "a continuation is never followed into what sits there now")
    #expect(fields["complete-suffix"] == false)
    await rig.close()
  }
  // @use-case:end records.output.a-continuation-into-purged-bytes-ends-honestly#unit-tests.a-continuation-into-a-swept-generation-says-so
}
