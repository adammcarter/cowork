//: @use-case:daemon.departure.death_after_stop_decisions_is_recovered
import Testing
import TestSupport

@Suite("daemon.departure.death_after_stop_decisions_is_recovered")
struct DeathAfterStopDecisionsIsRecoveredTests {
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.decision).run(skipClaimFirst: false)
  }
}

//: @use-case:end daemon.departure.death_after_stop_decisions_is_recovered
