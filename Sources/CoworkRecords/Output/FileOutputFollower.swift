import Foundation

struct FileOutputFollower: OutputFollowing {
  let root: URL
  func tail(
    _ stream: WorkerStream,
    of id: DispatchID,
    after: Int,
    limit: Int,
  ) async throws -> CapturedOutput {
    guard after >= 0, limit > 0, limit <= 65536, !id.isLegacy else {
      throw OutputStoreFailure.unreadable(id, "invalid native stream tail request")
    }
    let directory = root.appending(path: "dispatches/\(id.value)")
    let ledgerURL = directory.appending(path: "output.json")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = RecordDates.decoding
    let ledger: OutputLedger
    do { ledger = try decoder.decode(OutputLedger.self, from: OutputFile(url: ledgerURL).read())
    } catch CocoaError.fileReadNoSuchFile { return .empty } catch let error as POSIXError
      where error.code == .ENOENT { return .empty }
    try ledger.validate(id)
    let dropped = ledger.dropped[stream.rawValue] ?? 0
    let start = max(after, dropped)
    let target = OutputFile(url: directory.appending(path: "\(stream.rawValue).log"))
    let handle: FileHandle
    do { handle = try target.open() } catch let error as POSIXError where error.code == .ENOENT {
      return CapturedOutput(bytes: Data(), droppedBytes: start, sealed: ledger.sealedAt != nil)
    }
    defer { try? handle.close() }
    try handle.seek(toOffset: UInt64(start - dropped))
    return try CapturedOutput(
      bytes: handle.read(upToCount: limit) ?? Data(),
      droppedBytes: start,
      sealed: ledger.sealedAt != nil,
      redactions: ledger.redactions?[stream.rawValue] ?? 0,
      generation: ledger.generation,
      flushed: ledger.flushed?[stream.rawValue] ?? false,
    )
  }
}
