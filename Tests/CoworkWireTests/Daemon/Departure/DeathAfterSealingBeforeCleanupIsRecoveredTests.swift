//: @use-case:daemon.departure.death_after_sealing_before_cleanup_is_recovered
import Testing
import TestSupport

@Suite("daemon.departure.death_after_sealing_before_cleanup_is_recovered")
struct DeathAfterSealingBeforeCleanupIsRecoveredTests {
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.afterSeal).run(skipClaimFirst: false)
  }
}

//: @use-case:end daemon.departure.death_after_sealing_before_cleanup_is_recovered
