import Testing
import TestSupport

@Suite("daemon.departure.death-after-ending-before-sealing-is-recovered", .timeLimit(.minutes(1)))
struct DeathAfterEndingBeforeSealingIsRecoveredTests {
  // @use-case:daemon.departure.death-after-ending-before-sealing-is-recovered#unit-tests.successor-proof
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.beforeSeal).run(skipClaimFirst: false)
  }
  // @use-case:end daemon.departure.death-after-ending-before-sealing-is-recovered#unit-tests.successor-proof
}
