import CoworkDaemon

//: @use-case:tools.cancel.retries_completed_cancellation
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.cancel.retries_completed_cancellation")
struct RetriesCompletedCancellationTests {
  @Test func retry() async throws {
    let rig = try await WriteToolsRig.open()
    let launch = rig.stage.request(1)
    _ = try await rig.client.call(.startCorrelated(request: "start", launch: launch, row: "c"))
    let first = try await rig.client.call(.cancelCorrelated(request: "first", id: launch.id))
    guard case let .status(ended) = first else {
      Issue.record("first cancellation refused")
      await rig.close()
      return
    }
    let repeated = try await rig.client.call(.cancelCorrelated(request: "retry", id: launch.id))
    guard case let .status(same) = repeated else {
      Issue.record("completed cancellation retry refused")
      await rig.close()
      return
    }
    #expect(same == ended)
    #expect(same.completion != nil)
    await rig.close()
  }

  @Test(arguments: [DispatchState.succeeded, .failed])
  func `existing ending`(state: DispatchState) async throws {
    let rig = try await WriteToolsRig.open()
    var record = ToolsRig.record
    record.ending = Ending(state: state, at: Date(), exitStatus: 9)
    record.completion = Completion(at: Date(), processObserved: true)
    try await rig.stage.records.create(record)
    let result = try await rig.client.call(.cancelCorrelated(request: "retry", id: record.id))
    guard case let .status(found) = result else {
      Issue.record("completed non-owned record was refused")
      await rig.close()
      return
    }
    #expect(found == record)
    #expect(await rig.stage.spawner.handles.isEmpty)
    await rig.close()
  }
}

//: @use-case:end tools.cancel.retries_completed_cancellation
