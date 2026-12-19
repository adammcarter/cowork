import CoworkConfig
import CoworkContract
import CoworkWorkers
import Foundation
import Testing
import TestSupport

/// Only the referenced value enters a worker's environment; the file's other
/// names, its path and its contents never do.
@Suite(
  "config.credentials.nothing-from-the-file-reaches-a-worker-but-the-referenced-value",
  .timeLimit(.minutes(1)),
)
struct NothingFromTheFileReachesAWorkerButTheReferencedValueTests {
  // @use-case:config.credentials.nothing-from-the-file-reaches-a-worker-but-the-referenced-value#unit-tests.the-worker-sees-the-referenced-variable-and-not-the-file-s-other-names
  @Test func `the worker sees the referenced variable and not the file's other names`(
  ) async throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("WANTED=w\nUNWANTED_ONE=u1\nUNWANTED_TWO=u2\n")
    let spawner = MockSpawner()
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "WANTED")
    let records = MemoryRecordStore()
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": row],
      ),
      records: records,
      output: MemoryOutputStore(records: records),
      spawner: spawner,
      credentials: ResolvedCredentials(file: file, environment: [:]),
      coworkExecutable: "/opt/cowork",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
    )
    var random = SeededGenerator(seed: 9)
    let id = DispatchID(minting: &random, at: 9)
    let request = LaunchRequest(
      id: id,
      intent: "Leak check",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "t"),
    )
    let ending = try await (launcher.launch(request, as: "c")).settled()
    #expect(ending.state == .succeeded)
    let environment = try #require(await spawner.specs.first).environment
    #expect(environment["WANTED"] == "w")
    #expect(environment["UNWANTED_ONE"] == nil)
    #expect(environment["UNWANTED_TWO"] == nil)
    for (name, value) in environment {
      #expect(!value.contains(stage.envPath), "\(name) carries the file's path")
      #expect(!value.contains("u1") && !value.contains("u2"), "\(name) carries another value")
    }
  }
  // @use-case:end config.credentials.nothing-from-the-file-reaches-a-worker-but-the-referenced-value#unit-tests.the-worker-sees-the-referenced-variable-and-not-the-file-s-other-names
}
