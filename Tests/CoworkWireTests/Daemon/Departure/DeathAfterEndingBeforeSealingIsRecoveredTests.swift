//: @use-case:daemon.departure.death_after_ending_before_sealing_is_recovered
import Testing
import TestSupport

@Suite("daemon.departure.death_after_ending_before_sealing_is_recovered")
struct DeathAfterEndingBeforeSealingIsRecoveredTests {
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.beforeSeal).run(skipClaimFirst: false)
  }
}

//: @use-case:end daemon.departure.death_after_ending_before_sealing_is_recovered
