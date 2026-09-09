import CoworkRecords
import Foundation

/// The one gate every settlement goes through. The first ending wins; the
/// record is ended, output finalized, launch files reconciled, then completion written.
actor Settler: Settling {
  private let id: DispatchID
  private let records: any RecordStoring
  private let output: any OutputStoring
  private var workspaceCleanup: (any WorkspaceCleaning)?
  private let homes: (any IsolatedHomeProviding)?
  private let files: any LaunchFileWriting
  /// Whoever else is holding waiters. Marks persistence before it starts and
  /// announces its outcome only after both stores and cleanup have finished.
  private let watching: (any SettlementWatching)?
  private var reserved: Ending?
  private var durable: Ending?
  private var persisting = false
  private var result: Result<Ending, SettlementFault>?
  private var waiters: [CheckedContinuation<Result<Ending, SettlementFault>, Never>] = []

  init(
    id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    files: any LaunchFileWriting,
    watching: (any SettlementWatching)? = nil,
    homes: (any IsolatedHomeProviding)? = nil,
    workspaceCleanup: (any WorkspaceCleaning)? = nil,
  ) {
    self.homes = homes
    self.workspaceCleanup = workspaceCleanup
    self.id = id
    self.records = records
    self.output = output
    self.files = files
    self.watching = watching
  }

  func cleanup(using cleanup: any WorkspaceCleaning) {
    workspaceCleanup = cleanup
  }

  /// Claim the stop cause before issuing the operation that provokes an exit.
  func reserve(_ ending: Ending) -> Bool {
    guard reserved == nil else { return false }
    reserved = ending
    return true
  }

  func decide(_ ending: Ending) async throws(SettlementFault) -> Bool {
    guard reserve(ending) else { return false }
    let chosen = try await record(ending)
    reserved = chosen
    return chosen.state == .cancelled || chosen.state == .timedOut || chosen.state == .failed
  }

  func fail(_ fault: SettlementFault) async {
    guard !persisting, result == nil else { return }
    persisting = true
    try? await records.fault(id, because: fault.description)
    await publish(.failure(fault))
  }

  func settle(
    _ proposed: Ending,
    outputFault: OutputStoreFailure? = nil,
    processObserved: Bool = true,
    notes: [String] = [],
  ) async {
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
        if let kernel = output as? any KernelOutputStoring {
          try await kernel.finalize(id, transforming: { DetachedRedactor() })
        } else {
          try await output.finalize(id)
        }
      } catch {
        throw SettlementFault.output(error)
      }
      var cleanupNotes: [String]
      do {
        if try await records.shouldRemoveIsolatedHome(for: id) {
          try await homes?.remove(for: id)
        }
        cleanupNotes = try await files.removeAll(for: id)
      } catch {
        throw SettlementFault.cleanup("\(error)")
      }
      do {
        cleanupNotes += try await workspaceCleanup?.clean(
          id, ending: recorded, processObserved: processObserved,
        ) ?? []
      } catch { throw SettlementFault.cleanup("\(error)") }
      do {
        try await records.complete(
          id,
          with: Completion(
            at: Date(),
            processObserved: processObserved,
            notes: notes + cleanupNotes,
          ),
        )
      } catch { throw SettlementFault.completion(error) }
      finished = .success(recorded)
    } catch {
      try? await records.fault(id, because: error.description)
      finished = .failure(error)
    }
    await publish(finished)
  }

  private func publish(_ finished: Result<Ending, SettlementFault>) async {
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
    if let durable {
      return durable
    }
    do {
      try await records.end(id, with: ending)
      let chosen = try await records.read(id)?.ending ?? ending
      durable = chosen
      return chosen
    } catch RecordStoreFailure.alreadyEnded {
      // The daemon may have claimed its own ending before signalling. Its
      // durable ending wins over the worker's induced event.
      do throws(RecordStoreFailure) {
        guard let held = try await records.read(id)?.ending else {
          throw RecordStoreFailure.unreadable(id, "an already-ended record has no ending")
        }
        durable = held
        return held
      } catch { throw .ending(error) }
    } catch { throw .ending(error) }
  }
}
