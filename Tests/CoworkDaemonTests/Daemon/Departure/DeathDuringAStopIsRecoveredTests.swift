//: @use-case:daemon.departure.death_during_a_stop_is_recovered
import Testing
import TestSupport

@Suite("daemon.departure.death_during_a_stop_is_recovered")
struct DeathDuringAStopIsRecoveredTests {
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.duringStop).run(skipClaimFirst: false)
  }
}

//: @use-case:end daemon.departure.death_during_a_stop_is_recovered
