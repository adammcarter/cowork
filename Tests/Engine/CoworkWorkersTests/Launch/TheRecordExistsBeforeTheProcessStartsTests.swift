//: @use-case:workers.launch.the_record_exists_before_the_process_starts
import CoworkRecords
import Testing
import TestSupport
@testable import CoworkWorkers

/// The record first, so a refusal has somewhere to land and nothing is ever
/// left running on paper that is not running in fact.
@Suite("workers.launch.the_record_exists_before_the_process_starts")
struct TheRecordExistsBeforeTheProcessStartsTests {
  @Test func `the record is running before spawn is called`() async throws {
    let stage = LaunchStage(script: .init(lingers: .seconds(5)))
    let handle = try await stage.launch()
    #expect(await stage.records.read(stage.id)?.state == .running)
    #expect(await stage.spawner.specs.count == 1)
    await handle.cancel()
  }

  @Test func `a refused spawn ends the record as failed with the refusal in its reason`(
  ) async throws {
    let stage = LaunchStage(script: .init(refusal: .noSuchExecutable("/bin/c")))
    await #expect(throws: LaunchRefusal.spawn(.noSuchExecutable("/bin/c"))) {
      try await stage.launch()
    }
    let record = try #require(await stage.records.read(stage.id))
    #expect(record.state == .failed)
    #expect(record.ending?.reason?.contains("/bin/c") == true)
  }

  @Test func `a refused invocation ends the record as failed and spawns nothing`() async throws {
    let stage = LaunchStage()
    await #expect(throws: LaunchRefusal.invocation(.rowTakesNoModel)) {
      try await stage.launch(stage.request(model: "opus"))
    }
    #expect(await stage.records.read(stage.id)?.state == .failed)
    #expect(await stage.spawner.specs.isEmpty)
  }

  @Test func `a row nobody declared is refused by name and no record is created`() async throws {
    let stage = LaunchStage()
    await #expect(throws: LaunchRefusal.noSuchRow("nope")) {
      try await stage.launcher.launch(stage.request(), as: "nope")
    }
    #expect(await stage.records.read(stage.id) == nil)
  }
}

//: @use-case:end workers.launch.the_record_exists_before_the_process_starts
