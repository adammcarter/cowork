import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.a-tool-call-is-a-continuation-and-never-an-answer")
struct AToolCallIsAContinuationAndNeverAnAnswerTests {
  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.a-tool-call-labelled-stop-fails-on-its-shape
  @Test func `a tool call labelled stop fails on its shape`() async throws {
    let outcome = try await relayed(
      message: #""role":"assistant","content":null,"tool_calls":[{"id":"c1"}]"#,
      finish: "stop",
    )
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.dialect=message_carries_tool_calls")
    // The finish reason is not what disqualified it, so nobody is sent to look at it.
    #expect(!outcome.notes.contains("endpoint.finish=stop"))
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.a-tool-call-labelled-stop-fails-on-its-shape

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.the-legacy-function-call-spelling-fails-the-same-way
  @Test func `the legacy function call spelling fails the same way`() async throws {
    let outcome = try await relayed(
      message: #""role":"assistant","content":null,"function_call":{"name":"f"}"#,
      finish: "stop",
    )
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.dialect=message_carries_a_function_call")
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.the-legacy-function-call-spelling-fails-the-same-way

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.real-text-beside-a-continuation-does-not-launder-it
  @Test func `real text beside a continuation does not launder it`() async throws {
    let outcome = try await relayed(
      message: #""role":"assistant","content":"here is the answer","tool_calls":[{"id":"c1"}]"#,
      finish: "stop",
    )
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.dialect=message_carries_tool_calls")
    #expect(outcome.answer.isEmpty)
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.real-text-beside-a-continuation-does-not-launder-it

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.an-empty-tool-call-array-is-still-a-continuation
  @Test func `an empty tool call array is still a continuation`() async throws {
    let outcome = try await relayed(
      message: #""role":"assistant","content":"answer","tool_calls":[]"#,
      finish: "stop",
    )
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.dialect=message_carries_tool_calls")
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.an-empty-tool-call-array-is-still-a-continuation

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.null-is-the-document-s-own-word-for-absence
  @Test(arguments: ["tool_calls", "function_call"])
  func `null is the document's own word for absence`(_ member: String) async throws {
    let outcome = try await relayed(
      message: #""role":"assistant","content":"answer","\#(member)":null"#,
      finish: "stop",
    )
    #expect(outcome.succeeded)
    #expect(String(decoding: outcome.answer, as: UTF8.self) == "answer")
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.null-is-the-document-s-own-word-for-absence

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.the-same-text-with-no-continuation-still-succeeds
  @Test func `the same text with no continuation still succeeds`() async throws {
    let outcome = try await relayed(
      message: #""role":"assistant","content":"answer""#,
      finish: "stop",
    )
    #expect(outcome.succeeded)
    #expect(outcome.reason == nil)
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.the-same-text-with-no-continuation-still-succeeds

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.a-message-that-is-not-the-assistant-is-a-dialect-violation
  @Test func `a message that is not the assistant is a dialect violation`() async throws {
    let outcome = try await relayed(message: #""role":"tool","content":"answer""#, finish: "stop")
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.dialect=message_role_is_not_assistant")
  }

  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.a-message-that-is-not-the-assistant-is-a-dialect-violation

  // @use-case:backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.nothing-the-tool-request-named-is-acted-on
  @Test func `nothing the tool request named is acted on`() async throws {
    let stage = EndpointStage(
      body: Self.body(
        message: #""role":"assistant","content":null,"tool_calls":[{"id":"c1"}]"#,
        finish: "stop",
      ),
    )
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.ending?.reason == "endpoint.dialect=message_carries_tool_calls")
    // Exactly one request went out: a refused continuation is not retried as one.
    #expect(await stage.requestCount() == 1)
  }
  // @use-case:end backends.parity.a-tool-call-is-a-continuation-and-never-an-answer#unit-tests.nothing-the-tool-request-named-is-acted-on
}

private extension AToolCallIsAContinuationAndNeverAnAnswerTests {
  static func body(message: String, finish: String) -> String {
    """
    {"choices":[{"message":{\(message)},"finish_reason":"\(finish)"}]}
    """
  }

  func relayed(message: String, finish: String) async throws -> EndpointOutcome {
    let stage = EndpointStage(body: Self.body(message: message, finish: finish))
    return try await stage.relayed()
  }
}
