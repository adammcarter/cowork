import Testing
import TestSupport

@Suite("daemon.departure.death-after-stop-decisions-is-recovered", .timeLimit(.minutes(1)))
struct DeathAfterStopDecisionsIsRecoveredTests {
  // @use-case:daemon.departure.death-after-stop-decisions-is-recovered#unit-tests.successor-proof
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.decision).run(skipClaimFirst: false)
  }
  // @use-case:end daemon.departure.death-after-stop-decisions-is-recovered#unit-tests.successor-proof
}
