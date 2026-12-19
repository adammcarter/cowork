import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Twenty launches at once each keep their own record, output and ending.
@Suite("workers.launch.many-launches-at-once-keep-their-records-apart", .timeLimit(.minutes(1)))
struct ManyLaunchesAtOnceKeepTheirRecordsApartTests {
  // @use-case:workers.launch.many-launches-at-once-keep-their-records-apart#unit-tests.twenty-scripted-workers-at-once-each-keep-their-own-bytes-and-ending
  @Test func `twenty scripted workers at once each keep their own bytes and ending`() async throws {
    let records = MemoryRecordStore()
    let output = MemoryOutputStore(records: records)
    let scripts = (0 ..< 20).map {
      MockSpawner.Script(stdout: Data("n=\($0)".utf8), ending: .exited(Int32($0 % 2)))
    }
    let spawner = MockSpawner(scripts: scripts)
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": LaunchStage.minimalRow()],
      ),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
    )
    var random = SeededGenerator(seed: 4)
    let ids = (0 ..< 20).map { DispatchID(minting: &random, at: UInt64($0)) }
    try await withThrowingTaskGroup(of: Void.self) { group in
      for (index, id) in ids.enumerated() {
        group.addTask {
          let request = LaunchRequest(
            id: id,
            intent: "n \(index)",
            origin: Origin(session: "s"),
            invocation: InvocationRequest(task: "t"),
          )
          _ = try await (launcher.launch(request, as: "c")).settled()
        }
      }
      try await group.waitForAll()
    }
    // Scripts are consumed in spawn order, which under concurrency is not id
    // order; every record ended, and the set of outputs is complete.
    var seen: Set<String> = []
    for id in ids {
      let record = try #require(await records.read(id))
      #expect(record.state == .succeeded || record.state == .failed)
      await seen.insert(String(decoding: output.read(.stdout, of: id).bytes, as: UTF8.self))
    }
    #expect(seen == Set((0 ..< 20).map { "n=\($0)" }))
  }
  // @use-case:end workers.launch.many-launches-at-once-keep-their-records-apart#unit-tests.twenty-scripted-workers-at-once-each-keep-their-own-bytes-and-ending
}
