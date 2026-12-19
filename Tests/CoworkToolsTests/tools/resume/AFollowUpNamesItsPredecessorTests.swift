import CoworkContract
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.resume.a-follow-up-names-its-predecessor", .timeLimit(.minutes(1)))
struct AFollowUpNamesItsPredecessorTests {
  // @use-case:tools.resume.a-follow-up-names-its-predecessor#unit-tests.a-follow-up-names-its-predecessor
  @Test func `a resumed dispatch's status names the dispatch it followed`() async throws {
    let fields = try await status(of: Self.followUp)

    #expect(fields["predecessor"] == .string(Self.predecessor.value))
  }

  // @use-case:end tools.resume.a-follow-up-names-its-predecessor#unit-tests.a-follow-up-names-its-predecessor

  // @use-case:tools.resume.a-follow-up-names-its-predecessor#unit-tests.a-fresh-dispatch-names-none
  @Test func `a fresh dispatch's status names no predecessor`() async throws {
    let fields = try await status(of: ToolsRig.record)

    #expect(fields["predecessor"] == nil)
  }
  // @use-case:end tools.resume.a-follow-up-names-its-predecessor#unit-tests.a-fresh-dispatch-names-none
}

private extension AFollowUpNamesItsPredecessorTests {
  static let predecessor = DispatchID("d_00000000000000000000000002") ?? ToolsRig.record.id

  static var followUp: Record {
    var record = ToolsRig.record
    record.launchFacts = LaunchFacts(
      backendFingerprint: "fingerprint",
      workers: "detached",
      continuationAttempt: ContinuationAttempt(
        predecessor: predecessor,
        handleSent: "handle",
        acknowledged: nil,
      ),
    )
    return record
  }

  func status(of record: Record) async throws -> [String: JSON] {
    let rig = try await WriteToolsRig.open()
    try await rig.stage.records.create(record)
    try await rig.stage.records.end(record.id, with: Ending(state: .succeeded, at: Date()))
    let tool = try #require(readTools(daemon: rig.client, session: "s")
      .first { $0.name == "dispatch_status" })
    let answer = await tool.call(arguments: ["id": .string(record.id.value)])
    await rig.close()
    return try #require(answer.value["structuredContent"].object)
  }
}
