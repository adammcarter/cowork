//: @use-case:daemon.departure.death_after_a_successor_skips_custody_is_recovered
import Testing
import TestSupport

@Suite("daemon.departure.death_after_a_successor_skips_custody_is_recovered")
struct DeathAfterASuccessorSkipsCustodyIsRecoveredTests {
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.decision).run(skipClaimFirst: true)
  }
}

//: @use-case:end daemon.departure.death_after_a_successor_skips_custody_is_recovered
