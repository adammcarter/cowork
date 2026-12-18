import CoworkFiles
import Foundation

struct FileOutputFollower: OutputFollowing {
  let root: URL
  private let inspecting: any FileStatusReading

  init(root: URL, inspecting: any FileStatusReading = KernelFileStatus()) {
    self.root = root
    self.inspecting = inspecting
  }

  // @use-case:binary.live-mirror#code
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
    guard let ledger = try readLedger(at: ledgerURL, of: id) else { return .empty }
    let dropped = ledger.dropped[stream.rawValue] ?? 0
    let start = max(after, dropped)
    let target = OutputFile(
      url: directory.appending(path: "\(stream.rawValue).log"),
      inspecting: inspecting,
    )
    do {
      let handle = try target.open()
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
    } catch let error as POSIXError where error.code == .ENOENT {
      return CapturedOutput(bytes: Data(), droppedBytes: start, sealed: ledger.sealedAt != nil)
    } catch {
      throw OutputStoreFailure.unreadable(id, "cannot follow \(target.url.path): \(error)")
    }
  }

  // @use-case:end binary.live-mirror#code

  private func readLedger(at url: URL, of id: DispatchID) throws -> OutputLedger? {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = RecordDates.decoding
    do {
      let ledger = try decoder.decode(
        OutputLedger.self,
        from: OutputFile(url: url, inspecting: inspecting).read(),
      )
      try ledger.validate(id)
      return ledger
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    } catch let error as POSIXError where error.code == .ENOENT {
      return nil
    } catch {
      throw OutputStoreFailure.unreadable(id, "cannot read output ledger \(url.path): \(error)")
    }
  }
}
