import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("records.output.transcript-age-preserves-history-and-evidence")
struct TranscriptAgePreservesHistoryAndEvidenceTests {
  // @use-case:records.output.transcript-age-preserves-history-and-evidence#unit-tests.age-and-byte-passes-preserve-history-and-ineligible-evidence
  @Test func `age and byte passes preserve history and ineligible evidence`() async throws {
    let fixture = try RetentionFixture(ceiling: 0)
    let now = Date()
    let completion = Completion(at: now, processObserved: true)
    let expired = try await fixture.put(
      1,
      sealedAt: now.addingTimeInterval(-61),
      completion: completion,
    )
    let boundary = try await fixture.put(
      2,
      sealedAt: now.addingTimeInterval(-60),
      completion: completion,
    )
    let unresolved = try await fixture.put(
      3,
      sealedAt: now.addingTimeInterval(-61),
      completion: nil,
    )
    let future = try await fixture.put(
      4,
      sealedAt: now.addingTimeInterval(1),
      completion: completion,
    )
    let live = try await fixture.put(5, sealedAt: nil, completion: nil)
    let eligible: Set<DispatchID> = [expired, boundary, future]
    let output: any OutputStoring = fixture.output
    #expect(try await output
      .sweepExpired(before: now.addingTimeInterval(-60), eligible: eligible) == [expired])
    #expect(try await output.read(.stdout, of: boundary).bytes.count == 10)
    #expect(try await output.read(.stdout, of: future).bytes.count == 10)
    #expect(try await output.sweepSealed(eligible: eligible) == [boundary, future])
    #expect(try await output.read(.stdout, of: unresolved).bytes.count == 10)
    #expect(try await output.read(.stdout, of: live).bytes.count == 10)
    #expect(try await fixture.records.list().count == 5)
    #expect(try await fixture.records.read(expired)?.continuation == "continuation")
    #expect(try await output.sweepExpired(before: now, eligible: eligible).isEmpty)
    #expect(!FileManager.default
      .fileExists(atPath: fixture.root.url.appending(path: "dispatches/\(expired.value)/stdout.log")
        .path))
  }
  // @use-case:end records.output.transcript-age-preserves-history-and-evidence#unit-tests.age-and-byte-passes-preserve-history-and-ineligible-evidence
}
