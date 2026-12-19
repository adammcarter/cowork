import CoworkConfig
import CoworkContract
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("backends.capabilities.a-listing-starts-nothing-and-records-nothing")
struct AListingStartsNothingAndRecordsNothingTests {
  // @use-case:backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.one-row-comes-back-for-every-backend-the-snapshot-lists
  @Test func `one row comes back for every backend the snapshot lists`() async throws {
    let rig = try await open()
    let rows = try await rig.list().rows
    #expect(rows.map(\.id).sorted() == ["one", "p", "q", "two"])
    await rig.close()
  }

  // @use-case:end backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.one-row-comes-back-for-every-backend-the-snapshot-lists

  // @use-case:backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.nothing-is-spawned-and-nothing-is-recorded
  @Test func `nothing is spawned and nothing is recorded`() async throws {
    let rig = try await open()
    _ = try await rig.list()
    #expect(await rig.stage.spawner.handles.isEmpty)
    #expect(try await rig.stage.records.list().isEmpty)
    #expect(await rig.stage.stillRunning().isEmpty)
    await rig.close()
  }

  // @use-case:end backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.nothing-is-spawned-and-nothing-is-recorded

  // @use-case:backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.each-probeable-endpoint-gets-exactly-one-bounded-get-to-its-models-path
  @Test func `each probeable endpoint gets exactly one bounded GET to its models path`()
    async throws
  {
    let rig = try await open()
    _ = try await rig.list()
    let requests = await rig.probe.requests
    #expect(requests.count == 2)
    #expect(requests.allSatisfy { $0.httpMethod == "GET" })
    #expect(requests.compactMap(\.url?.path).sorted() == ["/v1/models", "/v1/models"])
    #expect(await rig.probe.bounds.allSatisfy { $0 <= .seconds(3) })
    await rig.close()
  }

  // @use-case:end backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.each-probeable-endpoint-gets-exactly-one-bounded-get-to-its-models-path

  // @use-case:backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.listing-repeatedly-still-starts-nothing-and-records-nothing
  @Test func `listing repeatedly still starts nothing and records nothing`() async throws {
    let rig = try await open()
    for _ in 0 ..< 5 {
      _ = try await rig.list()
    }
    #expect(await rig.stage.spawner.handles.isEmpty)
    #expect(try await rig.stage.records.list().isEmpty)
    // Fresh every time, so five calls are five observations and not one cached.
    #expect(await rig.probe.requests.count == 10)
    await rig.close()
  }
  // @use-case:end backends.capabilities.a-listing-starts-nothing-and-records-nothing#unit-tests.listing-repeatedly-still-starts-nothing-and-records-nothing
}

private extension AListingStartsNothingAndRecordsNothingTests {
  func open() async throws -> BackendListingRig {
    try await BackendListingRig.open(configuration: Configuration(
      schemaVersion: 1,
      general: General(attachment: .detached),
      providers: [
        "p": BackendFixtures.endpoint(host: "one.invalid"),
        "q": BackendFixtures.endpoint(host: "two.invalid"),
      ],
      clis: ["one": LaunchStage.minimalRow(), "two": LaunchStage.minimalRow()],
    ))
  }
}
