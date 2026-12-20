import CoworkBackends
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.an-endpoint-answer-rides-its-ending")
struct AnEndpointAnswerRidesItsEndingTests {
  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-stop-completion-carries-its-message-as-the-answer
  @Test func `a stop completion carries its message as the answer`() async throws {
    let settled = try await EndpointStage(body: Self.completion("17 x 23 = 391.")).settle()

    let record = try #require(settled.record)
    #expect(record.ending?.state == .succeeded)
    #expect(record.ending?.answer == "17 x 23 = 391.")
    // Kept beside the transcript, never in place of it, and no rule is credited.
    #expect(String(decoding: settled.stdout, as: UTF8.self) == "17 x 23 = 391.")
    #expect(record.outputRule == nil)
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-stop-completion-carries-its-message-as-the-answer

  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-refused-response-carries-no-answer
  @Test(arguments: [500, 202, 302])
  func `a refused response carries no answer`(_ status: Int) async throws {
    let settled = try await EndpointStage(status: status, body: Self.completion("hidden")).settle()

    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.ending?.answer == nil)
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-refused-response-carries-no-answer

  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-tool-request-carries-no-answer
  @Test func `a tool request carries no answer`() async throws {
    let body = #"{"choices":[{"message":{"role":"assistant","content":"text","#
      + #""tool_calls":[{"id":"t"}]},"finish_reason":"stop"}]}"#
    let record = try #require(await EndpointStage(body: body).settle().record)

    #expect(record.ending?.state == .failed)
    #expect(record.ending?.answer == nil)
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-tool-request-carries-no-answer

  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-cut-transfer-carries-no-answer
  @Test func `a cut transfer carries no answer`() async throws {
    let cut = String(Self.completion("half").prefix(30))
    let settled = try await EndpointStage(body: cut, fault: -1005).settle()

    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.ending?.answer == nil)
    // What arrived is still the transcript.
    #expect(!settled.stdout.isEmpty)
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-cut-transfer-carries-no-answer

  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-late-response-never-becomes-the-cancelled-ending-answer
  @Test func `a late response never becomes the cancelled ending's answer`() async throws {
    let stage = EndpointStage(body: Self.completion("late"), held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    while await !stage.stationEntered() {
      await Task.yield()
    }
    // The cancellation stands before the answer lands, so the answer is late.
    await stage.ended()
    await stage.letAnswerThrough()
    await cancelling.value

    let settled = await stage.read()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .cancelled)
    #expect(record.ending?.answer == nil)
    #expect(String(decoding: settled.stdout, as: UTF8.self) == "late")
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-late-response-never-becomes-the-cancelled-ending-answer

  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-length-completion-keeps-its-half-answer
  @Test func `a length completion keeps its half answer`() async throws {
    let body = Self.completion("seventeen times", finish: "length")
    let record = try #require(await EndpointStage(body: body).settle().record)

    #expect(record.ending?.state == .failed)
    #expect(record.ending?.reason == "endpoint.finish=length")
    #expect(record.ending?.answer == "seventeen times")
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.a-length-completion-keeps-its-half-answer

  // @use-case:backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.an-echoed-credential-is-redacted-in-the-answer
  @Test func `an echoed credential is redacted in the answer`() async throws {
    let stage = EndpointStage(
      body: Self.completion("key is stage-secret-value"),
      secret: "stage-secret-value",
    )
    let settled = try await stage.settle()

    let answer = try #require(settled.record?.ending?.answer)
    #expect(!answer.contains("stage-secret-value"))
    #expect(answer == String(decoding: settled.stdout, as: UTF8.self))
  }

  // @use-case:end backends.parity.an-endpoint-answer-rides-its-ending#unit-tests.an-echoed-credential-is-redacted-in-the-answer
}

private extension AnEndpointAnswerRidesItsEndingTests {
  static func completion(_ text: String, finish: String = "stop") -> String {
    #"{"choices":[{"message":{"role":"assistant","content":"\#(text)"},"#
      + #""finish_reason":"\#(finish)"}]}"#
  }
}
