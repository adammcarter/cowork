//: @use-case:daemon.inheritance.detached_transcripts_survive_owner_death
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("daemon.inheritance.detached_transcripts_survive_owner_death")
struct DetachedTranscriptsSurviveOwnerDeathTests {
  @Test(arguments: ["crash", "stop"])
  func `real daemon successor`(_ mode: String) async throws {
    let result = try await DetachedJourney.run(mode)
    #expect(result.contains("detached: green"), "\(result)")
  }

  @Test(.soak) func `repeated real daemon replacement`() async throws {
    for _ in 0 ..< 3 {
      try await `real daemon successor`("crash")
    }
  }
}

//: @use-case:end daemon.inheritance.detached_transcripts_survive_owner_death
