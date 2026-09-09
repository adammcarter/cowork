//: @use-case:conversations.followup.a_failed_resume_reads_as_no_success
import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.a_failed_resume_reads_as_no_success")
struct AFailedResumeReadsAsNoSuccessTests {
  @Test func `silence earns no verdict beyond unwitnessed`() async throws {
    let failed = try await Self.failedResume()
    #expect(failed.continuation == nil)
    #expect(failed.continuationVerdict == .unwitnessed)
    let fields = try await Self.status(of: failed)
    #expect(fields["continuation-handle-sent"] == "present")
    #expect(fields["continuation-handle-returned"] == "absent")
    #expect(fields["continuation-verdict"] == "unwitnessed")
    #expect(fields["verdict"] == "failed")
  }

  @Test func `nothing back is a different fact from something else back`() async throws {
    var attempted = try await Self.failedResume()
    let silent = try await Self.status(of: attempted)
    attempted.continuation = "h_started_over"
    let substituted = try await Self.status(of: attempted)
    #expect(silent["continuation-handle-returned"] == "absent")
    #expect(substituted["continuation-handle-returned"] == "present")
    #expect(silent["continuation-verdict"] == substituted["continuation-verdict"])
  }

  @Test func `no chain continues past a resume that did not happen`() async throws {
    let stage = LaunchChoicesStage()
    let failed = try await Self.failedResume(on: stage)
    try await stage.records.create(failed)
    await #expect(throws: ConversationFailure.noContinuation) {
      try await stage.records.followUp(
        failed.id,
        request: stage.request(seed: 3),
        configuration: stage.configuration,
      )
    }
  }
}

private extension AFailedResumeReadsAsNoSuccessTests {
  /// A follow-up that was admitted, launched, and whose worker exited without
  /// writing anything a handle could be read out of.
  static func failedResume(
    on stage: LaunchChoicesStage = LaunchChoicesStage(),
  ) async throws -> Record {
    let predecessor = try await stage.predecessor(handle: "h_expired_7c1")
    let next = try await stage.records.followUp(
      predecessor.id,
      request: stage.request(seed: 2),
      configuration: stage.configuration,
    )
    var record = try next.request.admittedRecord(
      backend: next.row,
      configuration: stage.configuration,
    )
    record.ending = Ending(state: .failed, at: Date(), exitStatus: 1, reason: "no such session")
    return record
  }

  static func status(of record: Record) async throws -> [String: JSON] {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.status(record))
    let tool = try #require(readTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_status" })
    let result = await tool.call(arguments: ["id": .string(record.id.value)])
    return try #require(result.value["structuredContent"].object)
  }
}

//: @use-case:end conversations.followup.a_failed_resume_reads_as_no_success
