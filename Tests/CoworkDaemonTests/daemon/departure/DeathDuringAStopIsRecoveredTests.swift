import Testing
import TestSupport

@Suite("daemon.departure.death-during-a-stop-is-recovered", .timeLimit(.minutes(1)))
struct DeathDuringAStopIsRecoveredTests {
  // @use-case:daemon.departure.death-during-a-stop-is-recovered#unit-tests.successor-proof
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.duringStop).run(skipClaimFirst: false)
  }
  // @use-case:end daemon.departure.death-during-a-stop-is-recovered#unit-tests.successor-proof
}
