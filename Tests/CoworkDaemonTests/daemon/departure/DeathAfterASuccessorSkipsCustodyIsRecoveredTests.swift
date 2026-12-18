import Testing
import TestSupport

@Suite(
  "daemon.departure.death-after-a-successor-skips-custody-is-recovered",
  .timeLimit(.minutes(1)),
)
struct DeathAfterASuccessorSkipsCustodyIsRecoveredTests {
  // @use-case:daemon.departure.death-after-a-successor-skips-custody-is-recovered#unit-tests.successor-proof
  @Test func `successor proof`() async throws {
    try await CompletionCrashProof(.decision).run(skipClaimFirst: true)
  }
  // @use-case:end daemon.departure.death-after-a-successor-skips-custody-is-recovered#unit-tests.successor-proof
}
