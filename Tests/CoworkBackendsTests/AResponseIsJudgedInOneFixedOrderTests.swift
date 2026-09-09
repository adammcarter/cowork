//: @use-case:backends.parity.a_response_is_judged_in_one_fixed_order
import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.a_response_is_judged_in_one_fixed_order")
struct AResponseIsJudgedInOneFixedOrderTests {
  @Test(arguments: [401, 404, 429, 500, 502])
  func `an error status is refused on the status, and its body is never opened`(
    _ status: Int,
  ) async throws {
    let outcome = try await relayed(status: status, body: Self.stopCompletion)
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.http=\(status)")
    #expect(outcome.notes.contains("endpoint.http=\(status)"))
    // The finish reason the body carried appears nowhere: the body was never opened.
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.finish=") })
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.dialect=") })
    #expect(outcome.answer.isEmpty)
  }

  @Test(arguments: [201, 202, 206, 207])
  func `the rejection is not 200, never outside 2xx`(_ status: Int) async throws {
    let outcome = try await relayed(status: status, body: Self.stopCompletion)
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.http=\(status)")
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.finish=") })
  }

  @Test(arguments: [301, 302, 303, 307, 308])
  func `a redirect is named as a redirect`(_ status: Int) async throws {
    let outcome = try await relayed(status: status, body: Self.stopCompletion)
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.redirect=\(status)")
    #expect(!outcome.notes.contains("endpoint.http=\(status)"))
  }

  @Test(arguments: ["length", "content_filter", "tool_calls"])
  func `a finish reason that is not stop fails and is quoted exactly`(
    _ reason: String,
  ) async throws {
    let outcome = try await relayed(status: 200, body: Self.completion(finish: reason))
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.finish=\(reason)")
    #expect(outcome.notes.contains("endpoint.http=200"))
    // The half answer is kept: it is what the provider actually said.
    #expect(String(decoding: outcome.answer, as: UTF8.self) == "answer")
  }

  @Test func `exactly 200 with one plain assistant message and stop succeeds`() async throws {
    let outcome = try await relayed(status: 200, body: Self.stopCompletion)
    #expect(outcome.succeeded)
    #expect(outcome.reason == nil)
    #expect(outcome.notes.contains("endpoint.http=200"))
    #expect(outcome.notes.contains("endpoint.finish=stop"))
    #expect(String(decoding: outcome.answer, as: UTF8.self) == "answer")
  }

  @Test func `an unreadable body under an error status is refused on the status`() async throws {
    let outcome = try await relayed(status: 503, body: "<html>gateway</html>")
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.http=503")
    // Never a complaint about the body's shape — the body was never opened.
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.dialect=") })
  }

  @Test func `an unreadable body under 200 is a dialect violation`() async throws {
    let outcome = try await relayed(status: 200, body: "<html>gateway</html>")
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.dialect=body_is_not_json")
    #expect(outcome.notes.contains("endpoint.http=200"))
  }

  @Test func `the status cowork saw is retained on the record`() async throws {
    let settled = try await EndpointStage(status: 429, body: Self.stopCompletion).settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.ending?.reason == "endpoint.http=429")
    #expect(record.completion?.notes.contains("endpoint.http=429") == true)
    #expect(!(record.completion?.notes.contains { $0.hasPrefix("endpoint.finish=") } ?? true))
  }

  @Test func `a body carrying no finish reason is left to the dialect shape rule`() async throws {
    let outcome = try await relayed(
      status: 200,
      body: #"{"choices":[{"message":{"role":"assistant","content":"answer"}}]}"#,
    )
    #expect(outcome.succeeded)
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.finish=") })
  }
}

private extension AResponseIsJudgedInOneFixedOrderTests {
  static let stopCompletion = completion(finish: "stop")

  static func completion(finish: String) -> String {
    """
    {"choices":[{"message":{"role":"assistant","content":"answer"},\
    "finish_reason":"\(finish)"}]}
    """
  }

  func relayed(status: Int, body: String) async throws -> EndpointOutcome {
    let stage = EndpointStage(status: status, body: body)
    return try await stage.relayed()
  }
}

//: @use-case:end backends.parity.a_response_is_judged_in_one_fixed_order
