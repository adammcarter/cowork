import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("tools.rendering.no-failure-detail-reaches-the-client")
struct NoFailureDetailReachesTheClientTests {
  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-refused-launch-stores-its-word
  @Test
  func `a refused launch stores its word, with its text beside it`() async throws {
    let fixture = try CredentialFileStage()
    let file = try fixture.env("KEY=from-file\n", mode: 0o000)
    var row = LaunchStage.minimalRow()
    row.credential = fixture.reference("KEY")
    let stage = LaunchStage(
      row: row,
      credentials: ResolvedCredentials(file: file, environment: [:]),
    )

    _ = try? await stage.launch(stage.request())

    let ending = try #require(await stage.records.read(stage.id)?.ending)
    #expect(ending.state == .failed)
    #expect(ending.reason == "credential_source")
    #expect(ending.detail?.contains(fixture.envPath) == true)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-refused-launch-stores-its-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-settlement-fault-stores-its-word
  @Test
  func `a settlement fault stores its word, with its text beside it`() async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    await store.fail(seal: true)
    let settler = Settler(id: id, records: store, output: store, files: MemoryLaunchFiles())

    await settler.settle(Ending(state: .succeeded, at: Date()))

    let record = try #require(await store.read(id))
    #expect(record.settlementFault == "settlement.output_unsealed")
    #expect(record.settlementFaultDetail?.contains("seal refused") == true)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-settlement-fault-stores-its-word

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-driver-failure-ends-on-a-fixed-word
  @Test
  func `a driver failure that is not the driver's own ends on one fixed word, never its text`() {
    let foreign = Run.failedReason(HostileError())
    let own = Run.failedReason(SessionDriverFailure.journalUnavailable)

    #expect(foreign == "session.protocol_failure")
    #expect(own == SessionDriverFailure.journalUnavailable.rawValue)
  }
  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#unit-tests.a-driver-failure-ends-on-a-fixed-word
}

private extension NoFailureDetailReachesTheClientTests {
  /// An error with no word, whose text is a path and a type name.
  struct HostileError: Error, CustomStringConvertible {
    let description = "/Users/someone/.cowork/x CoworkWorkers.Run \u{1B}[31m"
  }
}
