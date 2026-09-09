//: @use-case:backends.parity.a_late_response_is_retained_beneath_its_cancellation
import CoworkBackends
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.a_late_response_is_retained_beneath_its_cancellation")
struct ALateResponseIsRetainedBeneathItsCancellationTests {
  @Test func `a completion landing after the cancellation cannot promote itself`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.stationReached(stage)
    await stage.letAnswerThrough()
    await cancelling.value
    let settled = await stage.read()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .cancelled)
    // The late completion is evidence, never a verdict.
    #expect(record.ending?.reason != "endpoint.finish=stop")
  }

  @Test func `the late response is retained beneath the ending that stood`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.stationReached(stage)
    await stage.letAnswerThrough()
    await cancelling.value
    let settled = await stage.read()
    #expect(String(decoding: settled.stdout, as: UTF8.self) == "answer")
    let record = try #require(settled.record)
    #expect(record.completion?.notes.contains("endpoint.late_response_retained") == true)
    #expect(record.completion?.notes.contains("endpoint.finish=stop") == true)
  }

  @Test func `a cancellation claims only that cowork stopped waiting`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.stationReached(stage)
    await stage.letAnswerThrough()
    await cancelling.value
    let record = try #require(await stage.read().record)
    #expect(record.completion?.notes.contains("endpoint.remote_outcome=unknown") == true)
  }

  @Test func `an uncancelled dispatch carries no remote outcome claim`() async throws {
    let stage = EndpointStage(body: Self.completion)
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .succeeded)
    #expect(record.completion?.notes.contains("endpoint.remote_outcome=unknown") == false)
    #expect(record.completion?.notes.contains("endpoint.late_response_retained") == false)
  }

  @Test func `the ending is durable before the evidence path is closed`() async throws {
    let stage = EndpointStage(body: Self.completion, held: true)
    let handle = try await stage.launch()
    let cancelling = Task { await handle.cancel() }
    await Self.ended(stage)
    // The ending stands while the receive is still running: two things, in order.
    let midway = try #require(await stage.read().record)
    #expect(midway.ending?.state == .cancelled)
    #expect(midway.completion == nil)
    await stage.letAnswerThrough()
    await cancelling.value
    #expect(await stage.read().record?.completion != nil)
  }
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

  /// An ending has been claimed and written.
  static func ended(_ stage: EndpointStage) async {
    while await stage.read().record?.ending == nil {
      await Task.yield()
    }
  }
}

//: @use-case:end backends.parity.a_late_response_is_retained_beneath_its_cancellation
