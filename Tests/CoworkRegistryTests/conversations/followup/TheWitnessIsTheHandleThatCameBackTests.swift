import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.the-witness-is-the-handle-that-came-back")
struct TheWitnessIsTheHandleThatCameBackTests {
  // @use-case:conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.the-handle-that-came-back-settles-the-verdict
  @Test func `the handle that came back settles the verdict`() async throws {
    let attempted = try await Self.attempt(handle: "h_conspicuous_9f2")
    #expect(Self.verdict(of: attempted, returning: "h_conspicuous_9f2") == .continued)
    #expect(Self.verdict(of: attempted, returning: "h_started_over") == .unwitnessed)
    #expect(Self.verdict(of: attempted, returning: nil) == .unwitnessed)
  }

  // @use-case:end conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.the-handle-that-came-back-settles-the-verdict

  // @use-case:conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.a-dispatch-that-began-a-chain-has-no-verdict
  @Test func `a dispatch that began a chain has no verdict`() throws {
    let stage = LaunchChoicesStage()
    var fresh = try stage.request(seed: 7).admittedRecord(
      backend: "c",
      configuration: stage.configuration,
    )
    #expect(fresh.launchFacts?.continuationAttempt == nil)
    #expect(fresh.continuationVerdict == nil)
    fresh.continuation = "h_conspicuous_9f2"
    #expect(fresh.continuationVerdict == nil)
  }

  // @use-case:end conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.a-dispatch-that-began-a-chain-has-no-verdict

  // @use-case:conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.the-ending-and-the-verdict-stay-separate
  @Test func `the ending and the verdict stay separate`() async throws {
    var attempted = try await Self.attempt(handle: "h_conspicuous_9f2")
    attempted.continuation = "h_started_over"
    attempted.ending = Ending(state: .succeeded, at: Date())
    #expect(attempted.continuationVerdict == .unwitnessed)
    let fields = try await Self.status(of: attempted)
    #expect(fields["verdict"] == "succeeded")
    #expect(fields["continuation-verdict"] == "unwitnessed")
    #expect(fields["continuation-handle-returned"] == "present")
    #expect(fields["continuation-handle-sent"] == "present")
  }

  // @use-case:end conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.the-ending-and-the-verdict-stay-separate

  // @use-case:conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.neither-handle-is-ever-published
  @Test func `neither handle is ever published`() async throws {
    var attempted = try await Self.attempt(handle: "h_conspicuous_9f2")
    attempted.continuation = "h_conspicuous_9f2"
    let fields = try await Self.status(of: attempted)
    #expect(fields["continuation-verdict"] == "continued")
    let rendered = try String(decoding: JSON.object(fields).bytes(), as: UTF8.self)
    #expect(!rendered.contains("h_conspicuous_9f2"))
  }
  // @use-case:end conversations.followup.the-witness-is-the-handle-that-came-back#unit-tests.neither-handle-is-ever-published
}

private extension TheWitnessIsTheHandleThatCameBackTests {
  /// A follow-up admitted against a predecessor that issued `handle`, as the
  /// record it is written down as — before its own worker has said anything.
  static func attempt(handle: String) async throws -> Record {
    let stage = LaunchChoicesStage()
    let predecessor = try await stage.predecessor(handle: handle)
    let next = try await stage.records.followUp(
      predecessor.id,
      request: stage.request(seed: 2),
      configuration: stage.configuration,
    )
    return try next.request.admittedRecord(
      backend: next.row,
      configuration: stage.configuration,
    )
  }

  static func verdict(of record: Record, returning handle: String?) -> ContinuationVerdict? {
    var record = record
    record.continuation = handle
    return record.continuationVerdict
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
