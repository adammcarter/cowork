import CoworkBackends
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.a-late-response-is-retained-beneath-its-cancellation")
struct ALateResponseIsRetainedBeneathItsCancellationTests {
  // @use-case:backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.a-completion-landing-after-the-cancellation-cannot-promote-itself
  @Test func `a completion landing after the cancellation cannot promote itself`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.stationReached(stage)
    // The cancellation stands before the answer lands, so the answer is late.
    await stage.ended()
    await stage.letAnswerThrough()
    await cancelling.value
    let settled = await stage.read()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .cancelled)
    // The late completion is evidence, never a verdict.
    #expect(record.ending?.reason != "endpoint.finish=stop")
  }

  // @use-case:end backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.a-completion-landing-after-the-cancellation-cannot-promote-itself

  // @use-case:backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.the-late-response-is-retained-beneath-the-ending-that-stood
  @Test func `the late response is retained beneath the ending that stood`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.stationReached(stage)
    // The cancellation stands before the answer lands, so the answer is late.
    await stage.ended()
    await stage.letAnswerThrough()
    await cancelling.value
    let settled = await stage.read()
    #expect(String(decoding: settled.stdout, as: UTF8.self) == "answer")
    let record = try #require(settled.record)
    #expect(record.completion?.notes.contains("endpoint.late_response_retained") == true)
    #expect(record.completion?.notes.contains("endpoint.finish=stop") == true)
  }

  // @use-case:end backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.the-late-response-is-retained-beneath-the-ending-that-stood

  // @use-case:backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.a-cancellation-claims-only-that-cowork-stopped-waiting
  @Test func `a cancellation claims only that cowork stopped waiting`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.stationReached(stage)
    // The cancellation stands before the answer lands, so the answer is late.
    await stage.ended()
    await stage.letAnswerThrough()
    await cancelling.value
    let record = try #require(await stage.read().record)
    #expect(record.completion?.notes.contains("endpoint.remote_outcome=unknown") == true)
  }

  // @use-case:end backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.a-cancellation-claims-only-that-cowork-stopped-waiting

  // @use-case:backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.an-uncancelled-dispatch-carries-no-remote-outcome-claim
  @Test func `an uncancelled dispatch carries no remote outcome claim`() async throws {
    let stage = EndpointStage(body: Self.completion)
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .succeeded)
    #expect(record.completion?.notes.contains("endpoint.remote_outcome=unknown") == false)
    #expect(record.completion?.notes.contains("endpoint.late_response_retained") == false)
  }

  // @use-case:end backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.an-uncancelled-dispatch-carries-no-remote-outcome-claim

  // @use-case:backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.the-ending-is-durable-before-the-evidence-path-is-closed
  @Test func `the ending is durable before the evidence path is closed`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await stage.ended()
    // The ending stands while the receive is still running: two things, in order.
    let midway = try #require(await stage.read().record)
    #expect(midway.ending?.state == .cancelled)
    #expect(midway.completion == nil)
    await stage.letAnswerThrough()
    await cancelling.value
    #expect(await stage.read().record?.completion != nil)
  }

  // @use-case:end backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.the-ending-is-durable-before-the-evidence-path-is-closed

  // @use-case:backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.a-cancellation-that-stands-carries-its-claim-whichever-lands-first
  @Test(.soak) func `a cancellation that stands carries its claim, whichever lands first`(
  ) async throws {
    // A cancel and an answer released together race. Either may win, but a
    // cancelled ending is never left without what a cancellation claims.
    for _ in 0 ..< 5000 {
      let stage = EndpointStage(body: Self.completion, held: true)
      let handle = try await stage.launch()
      let cancelling = Task { await handle.cancel() }
      await Self.stationReached(stage)
      await stage.letAnswerThrough()
      await cancelling.value
      let record = try #require(await stage.read().record)
      let notes = record.completion?.notes ?? []
      let claimed = notes.contains("endpoint.remote_outcome=unknown") &&
        notes.contains("endpoint.late_response_retained")
      #expect(record.ending?.state == .cancelled ? claimed : !claimed)
    }
  }

  // @use-case:end backends.parity.a-late-response-is-retained-beneath-its-cancellation#unit-tests.a-cancellation-that-stands-carries-its-claim-whichever-lands-first
}

private extension ALateResponseIsRetainedBeneathItsCancellationTests {
  static let completion = """
  {"choices":[{"message":{"role":"assistant","content":"answer"},"finish_reason":"stop"}]}
  """

  /// The receive has reached the station and is waiting there.
  static func stationReached(_ stage: EndpointStage) async {
    while await !stage.stationEntered() {
      await Task.yield()
    }
  }
}
