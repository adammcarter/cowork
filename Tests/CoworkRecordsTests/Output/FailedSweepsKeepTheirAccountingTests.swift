//: @use-case:records.output.failed_sweeps_keep_their_accounting
import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("records.output.failed_sweeps_keep_their_accounting")
struct FailedSweepsKeepTheirAccountingTests {
  // The two files a worker's own process fills. Blocking the unlink of one
  // of those is what this proves; the transcript is written by the capture,
  // not the worker, and this fixture never fills one.
  @Test(arguments: WorkerStream.pipes)
  func `failed unlink retains accounting and the next sweep retries`(
    blocked: WorkerStream,
  ) async throws {
    let root = try TemporaryRoot()
    let id = WaitStage.mint()
    try await FileRecordStore(root: root.url).create(WaitStage.record(id))
    let output: any OutputStoring = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(sealedBytesTotal: 0),
    )
    for stream in WorkerStream.pipes {
      try await output.append(Data(repeating: 7, count: 10), to: stream, of: id)
    }
    try await output.seal(id)
    let path = root.url.appending(path: "dispatches/\(id.value)/\(blocked.rawValue).log").path
    #expect(chflags(path, UInt32(UF_IMMUTABLE)) == 0)
    defer { _ = chflags(path, 0) }
    await #expect(throws: OutputStoreFailure.self) { try await output.sweepSealed() }
    #expect(try await output.sealedBytes() == 20)
    #expect(try await output.read(blocked, of: id).bytes.count == 10)
    #expect(chflags(path, 0) == 0)
    #expect(try await output.sweepSealed() == [id])
    #expect(try await output.sealedBytes() == 0)
    #expect(try await output.sweepSealed().isEmpty)
  }
}

//: @use-case:end records.output.failed_sweeps_keep_their_accounting
