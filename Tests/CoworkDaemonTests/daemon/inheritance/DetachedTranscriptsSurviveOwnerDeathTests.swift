import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("daemon.inheritance.detached-transcripts-survive-owner-death")
struct DetachedTranscriptsSurviveOwnerDeathTests {
  // @use-case:daemon.inheritance.detached-transcripts-survive-owner-death#unit-tests.real-daemon-successor
  @Test(arguments: ["crash", "stop"])
  func `real daemon successor`(_ mode: String) async throws {
    let result = try await DetachedJourney.run(mode)
    #expect(result.contains("detached: green"), "\(result)")
  }

  // @use-case:end daemon.inheritance.detached-transcripts-survive-owner-death#unit-tests.real-daemon-successor

  // @use-case:daemon.inheritance.detached-transcripts-survive-owner-death#unit-tests.repeated-real-daemon-replacement
  @Test(.soak) func `repeated real daemon replacement`() async throws {
    for _ in 0 ..< 3 {
      try await `real daemon successor`("crash")
    }
  }
  // @use-case:end daemon.inheritance.detached-transcripts-survive-owner-death#unit-tests.repeated-real-daemon-replacement
}
