import Testing
import TestSupport

@Suite("daemon.departure.death-after-sealing-before-cleanup-is-recovered", .timeLimit(.minutes(1)))
struct DeathAfterSealingBeforeCleanupIsRecoveredTests {
  // @use-case:daemon.departure.death-after-sealing-before-cleanup-is-recovered#unit-tests.successor-proof
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.afterSeal).run(skipClaimFirst: false)
  }
  // @use-case:end daemon.departure.death-after-sealing-before-cleanup-is-recovered#unit-tests.successor-proof
}
