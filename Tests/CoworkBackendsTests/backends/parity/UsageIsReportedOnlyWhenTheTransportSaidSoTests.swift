import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.usage-is-reported-only-when-the-transport-said-so")
struct UsageIsReportedOnlyWhenTheTransportSaidSoTests {
  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.all-three-counts-are-reported-with-their-source
  @Test func `all three counts are reported with their source`() async throws {
    let outcome = try await relayed(
      usage: #""usage":{"prompt_tokens":11,"completion_tokens":22,"total_tokens":33}"#,
    )
    #expect(outcome.usage.source == .usageObject)
    #expect(outcome.usage.isReported)
    #expect(outcome.usage.promptTokens == 11)
    #expect(outcome.usage.completionTokens == 22)
    #expect(outcome.usage.totalTokens == 33)
    #expect(outcome.notes.contains("endpoint.usage=reported"))
    #expect(outcome.notes.contains("endpoint.usage_source=endpoint.usage_object"))
    #expect(outcome.notes.contains("endpoint.usage_prompt_tokens=11"))
    #expect(outcome.notes.contains("endpoint.usage_completion_tokens=22"))
    #expect(outcome.notes.contains("endpoint.usage_total_tokens=33"))
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.all-three-counts-are-reported-with-their-source

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.only-the-members-actually-read-are-rendered
  @Test func `only the members actually read are rendered`() async throws {
    let outcome = try await relayed(usage: #""usage":{"prompt_tokens":7}"#)
    #expect(outcome.usage.source == .usageObject)
    #expect(outcome.usage.promptTokens == 7)
    #expect(outcome.usage.completionTokens == nil)
    #expect(outcome.usage.totalTokens == nil)
    #expect(outcome.notes.contains("endpoint.usage_prompt_tokens=7"))
    // No total is invented from the counts that were read.
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.usage_total_tokens") })
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.usage_completion_tokens") })
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.only-the-members-actually-read-are-rendered

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-completion-carrying-no-usage-member-says-absent
  @Test func `a completion carrying no usage member says absent`() async throws {
    let outcome = try await relayed(usage: nil)
    #expect(outcome.usage.source == .usageAbsent)
    #expect(!outcome.usage.isReported)
    #expect(outcome.notes.contains("endpoint.usage=not_reported"))
    #expect(outcome.notes.contains("endpoint.usage_source=endpoint.usage_absent"))
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-completion-carrying-no-usage-member-says-absent

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-usage-member-nothing-can-be-read-from-says-unrecognized
  @Test(arguments: [
    #""usage":"lots""#,
    #""usage":{"input_tokens":5,"output_tokens":6}"#,
    #""usage":{"prompt_tokens":-1,"completion_tokens":"9","total_tokens":true}"#,
    #""usage":{"total_tokens":1.5}"#,
  ])
  func `a usage member nothing can be read from says unrecognized`(_ usage: String) async throws {
    let outcome = try await relayed(usage: usage)
    #expect(outcome.usage.source == .usageUnrecognized)
    #expect(!outcome.usage.isReported)
    #expect(outcome.notes.contains("endpoint.usage_source=endpoint.usage_unrecognized"))
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-usage-member-nothing-can-be-read-from-says-unrecognized

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.an-unreadable-count-leaves-the-members-beside-it-alone
  @Test func `an unreadable count leaves the members beside it alone`() async throws {
    let outcome = try await relayed(
      usage: #""usage":{"prompt_tokens":-4,"completion_tokens":8,"total_tokens":12.0}"#,
    )
    #expect(outcome.usage.source == .usageObject)
    #expect(outcome.usage.promptTokens == nil)
    #expect(outcome.usage.completionTokens == 8)
    #expect(outcome.usage.totalTokens == 12)
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.an-unreadable-count-leaves-the-members-beside-it-alone

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-refused-response-scavenges-nothing-from-a-usage-shaped-body
  @Test func `a refused response scavenges nothing from a usage shaped body`() async throws {
    let stage = EndpointStage(
      status: 500,
      body: Self.body(usage: #""usage":{"prompt_tokens":11,"total_tokens":33}"#),
    )
    let outcome = try await stage.relayed()
    #expect(!outcome.succeeded)
    #expect(outcome.usage.source == .responseNotJudged)
    #expect(!outcome.usage.isReported)
    #expect(outcome.notes.contains("endpoint.usage_source=endpoint.response_not_judged"))
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.usage_prompt_tokens") })
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-refused-response-scavenges-nothing-from-a-usage-shaped-body

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-cut-response-reports-no-usage
  @Test func `a cut response reports no usage`() async throws {
    let stage = EndpointStage(
      body: Self.body(usage: #""usage":{"total_tokens":33}"#),
      fault: -1005,
    )
    let outcome = try await stage.relayed()
    #expect(!outcome.succeeded)
    #expect(outcome.usage.source == .responseNotJudged)
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.usage_total_tokens") })
  }

  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-cut-response-reports-no-usage

  // @use-case:backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-length-completion-stays-failed-while-its-usage-survives
  @Test func `a length completion stays failed while its usage survives`() async throws {
    let stage = EndpointStage(
      body: Self.body(usage: #""usage":{"completion_tokens":4096}"#, finish: "length"),
    )
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.ending?.reason == "endpoint.finish=length")
    #expect(record.completion?.notes.contains("endpoint.usage_completion_tokens=4096") == true)
    #expect(record.completion?.notes.contains("endpoint.usage=reported") == true)
  }
  // @use-case:end backends.parity.usage-is-reported-only-when-the-transport-said-so#unit-tests.a-length-completion-stays-failed-while-its-usage-survives
}

private extension UsageIsReportedOnlyWhenTheTransportSaidSoTests {
  static func body(usage: String?, finish: String = "stop") -> String {
    let members = [
      #"{"choices":[{"message":{"role":"assistant","content":"answer"},"#,
      #""finish_reason":"\#(finish)"}]"#,
      usage.map { "," + $0 } ?? "",
      "}",
    ]
    return members.joined()
  }

  func relayed(usage: String?) async throws -> EndpointOutcome {
    let stage = EndpointStage(body: Self.body(usage: usage))
    return try await stage.relayed()
  }
}
