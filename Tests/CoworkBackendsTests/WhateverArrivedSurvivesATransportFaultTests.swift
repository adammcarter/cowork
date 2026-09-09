//: @use-case:backends.parity.whatever_arrived_survives_a_transport_fault
import CoworkBackends
import CoworkConfig
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.whatever_arrived_survives_a_transport_fault")
struct WhateverArrivedSurvivesATransportFaultTests {
  @Test func `a whole answer over the real transport still succeeds`() async throws {
    let station = LoopbackHTTPServer(.whole(status: 200, body: Self.completion))
    let base = try await station.start()
    defer { Task { await station.stop() } }
    let outcome = try await relayed(base: base)
    #expect(outcome.succeeded)
    #expect(String(decoding: outcome.answer, as: UTF8.self) == "answer")
  }

  @Test func `a body cut mid flight keeps its status line and its bytes`() async throws {
    let station = LoopbackHTTPServer(
      .cutMidBody(status: 200, prefix: Self.half, promising: 4096),
    )
    let base = try await station.start()
    defer { Task { await station.stop() } }
    let outcome = try await relayed(base: base)
    #expect(!outcome.succeeded)
    #expect(outcome.notes.contains("endpoint.http=200"))
    #expect(outcome.notes.contains { $0.hasPrefix("endpoint.transport=") })
    // The fault is named as itself rather than collapsed into "nothing answered".
    #expect(!outcome.notes.contains("endpoint.no_response"))
    #expect(String(decoding: outcome.answer, as: UTF8.self) == Self.half)
    // The incomplete body is never decoded as a completion.
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.finish=") })
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.dialect=") })
  }

  @Test func `a transport that answered nothing claims no response and no status`() async throws {
    let stage = EndpointStage(status: nil)
    let outcome = try await stage.relayed()
    #expect(!outcome.succeeded)
    #expect(outcome.reason == "endpoint.no_response")
    #expect(outcome.notes.contains("endpoint.no_response"))
    // No status is reported for a connection nobody answered.
    #expect(!outcome.notes.contains { $0.hasPrefix("endpoint.http=") })
    #expect(outcome.answer.isEmpty)
  }

  @Test func `what arrived is the transcript and the fault is on the record`() async throws {
    let stage = EndpointStage(status: 200, body: Self.half, fault: -1005)
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.ending?.reason == "endpoint.transport=-1005")
    #expect(record.completion?.notes.contains("endpoint.http=200") == true)
    #expect(String(decoding: settled.stdout, as: UTF8.self) == Self.half)
  }

  @Test func `nothing arrived at all is a claim of its own on the record`() async throws {
    let stage = EndpointStage(status: nil)
    let settled = try await stage.settle()
    let record = try #require(settled.record)
    #expect(record.ending?.state == .failed)
    #expect(record.completion?.notes.contains("endpoint.no_response") == true)
    #expect(!(record.completion?.notes.contains { $0.hasPrefix("endpoint.http=") } ?? true))
  }
}

private extension WhateverArrivedSurvivesATransportFaultTests {
  static let completion = """
  {"choices":[{"message":{"role":"assistant","content":"answer"},"finish_reason":"stop"}]}
  """

  static let half = #"{"choices":[{"message":{"role":"assis"#

  func relayed(base: String) async throws -> EndpointOutcome {
    let relay = providerRelay(http: catalogueHTTP(), credentials: EnvironmentCredentials([:]))
    return try await relay.perform(
      Provider(kind: .openAICompatible, baseURL: base),
      model: "m",
      task: "q",
      standing: nil,
    )
  }
}

//: @use-case:end backends.parity.whatever_arrived_survives_a_transport_fault
