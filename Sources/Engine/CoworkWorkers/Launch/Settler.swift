import CoworkRecords
import Foundation

/// The one gate every settlement goes through. The first ending wins; the
/// record is ended, then the output sealed, then the launch\'s files removed.
actor Settler: Settling {
  private let id: DispatchID
  private let records: any RecordStoring
  private let output: any OutputStoring
  private let files: any LaunchFileWriting
  /// Whoever else is holding waiters. Marks persistence before it starts and
  /// announces its outcome only after both stores and cleanup have finished.
  private let watching: (any SettlementWatching)?
  private var reserved: Ending?
  private var persisting = false
  private var result: Result<Ending, SettlementFault>?
  private var waiters: [CheckedContinuation<Result<Ending, SettlementFault>, Never>] = []

  init(
    id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    files: any LaunchFileWriting,
    watching: (any SettlementWatching)? = nil,
  ) {
    self.id = id
    self.records = records
    self.output = output
    self.files = files
    self.watching = watching
  }

  /// Claim the stop cause before issuing the operation that provokes an exit.
  func reserve(_ ending: Ending) -> Bool {
    guard reserved == nil else { return false }
    reserved = ending
    return true
  }

  func settle(_ proposed: Ending, outputFault: OutputStoreFailure?) async {
    guard !persisting, result == nil else { return }
    persisting = true
    let ending = reserved ?? proposed
    reserved = ending
    await watching?.settling(id)
    let finished: Result<Ending, SettlementFault>
    do throws(SettlementFault) {
      let recorded = try await record(ending)
      if let outputFault {
        throw .output(outputFault)
      }
      do {
        try await output.seal(id)
      } catch {
        throw SettlementFault.output(error)
      }
      finished = .success(recorded)
    } catch {
      finished = .failure(error)
    }
    files.removeAll(for: id)
    result = finished
    let waiting = waiters
    waiters = []
    for waiter in waiting {
      waiter.resume(returning: finished)
    }
    switch finished {
    case let .success(ending): await watching?.settled(id, with: ending)
    case let .failure(fault): await watching?.faulted(id, with: fault)
    }
  }

  func settled() async throws(SettlementFault) -> Ending {
    if let result {
      return try result.get()
    }
    let result = await withCheckedContinuation { waiters.append($0) }
    return try result.get()
  }

  private func record(_ ending: Ending) async throws(SettlementFault) -> Ending {
    do {
      try await records.end(id, with: ending)
      return ending
    } catch RecordStoreFailure.alreadyEnded {
      // The daemon may have claimed its own ending before signalling. Its
      // durable ending wins over the worker's induced event.
      do throws(RecordStoreFailure) {
        guard let held = try await records.read(id)?.ending else {
          throw RecordStoreFailure.unreadable(id, "an already-ended record has no ending")
        }
        return held
      } catch { throw .ending(error) }
    } catch { throw .ending(error) }
  }
}
