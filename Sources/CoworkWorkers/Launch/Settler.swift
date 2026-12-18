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
  /// Whoever ages transcripts when a seal happens. Nil for a caller that has no
  /// configured retention of its own.
  private let sealObserver: (any OutputSealObserving)?
  /// The resolved credential values this dispatch's kernel streams are
  /// redacted against at seal. Empty until the launch says otherwise.
  private var sealSecrets: Set<String>
  private var reserved: Ending?
  private var durable: Ending?
  private var persisting = false
  private var result: Result<Ending, SettlementFault>?
  private var waiters: [CheckedContinuation<Result<Ending, SettlementFault>, Never>] = []
  /// Told each time a waiter parks to wait for a settlement still in flight.
  private let waiterParked: @Sendable () -> Void

  init(
    id: DispatchID,
    records: any RecordStoring,
    output: any OutputStoring,
    files: any LaunchFileWriting,
    watching: (any SettlementWatching)? = nil,
    homes: (any IsolatedHomeProviding)? = nil,
    workspaceCleanup: (any WorkspaceCleaning)? = nil,
    sealObserver: (any OutputSealObserving)? = nil,
    sealSecrets: Set<String> = [],
    waiterParked: @escaping @Sendable () -> Void = {},
  ) {
    self.waiterParked = waiterParked
    self.sealSecrets = sealSecrets
    self.sealObserver = sealObserver
    self.homes = homes
    self.workspaceCleanup = workspaceCleanup
    self.id = id
    self.records = records
    self.output = output
    self.files = files
    self.watching = watching
  }

  /// What the seal redacts. Said by the launch once the environment is built,
  /// so the same values the pipe redactor knows reach the kernel-stream seal.
  func redactAtSeal(_ secrets: Set<String>) {
    sealSecrets.formUnion(secrets)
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
    containment: Containment = .unchecked,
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
      try await seal()
      let launchCleanup = try await reclaim(
        after: recorded, processObserved: processObserved, containment: containment,
      )
      do {
        try await records.complete(
          id,
          with: Completion(
            at: Date(),
            processObserved: processObserved,
            containment: containment,
            notes: notes + launchCleanup.notes,
            standingCleanup: launchCleanup.standing,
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

  /// Closes both streams for good, then tells whoever ages transcripts. The
  /// telling is BEFORE this dispatch is completed, so the transcript whose own
  /// seal ran the sweep is never eligible for it.
  private func seal() async throws(SettlementFault) {
    do {
      if let kernel = output as? any KernelOutputStoring {
        let secrets = sealSecrets
        try await kernel.finalize(id, transforming: { DetachedRedactor(secrets: secrets) })
      } else {
        try await output.finalize(id)
      }
    } catch {
      throw SettlementFault.output(error)
    }
    await sealObserver?.sealed(id)
  }

  /// The home, the launch files (whose carrier fate is observed, never
  /// assumed), then the workspace — which containment may hold back, and says
  /// so in its notes.
  private func reclaim(
    after ending: Ending, processObserved: Bool, containment: Containment,
  ) async throws(SettlementFault) -> LaunchCleanup {
    let cleanup: LaunchCleanup
    do {
      if try await records.shouldRemoveIsolatedHome(for: id) {
        try await homes?.remove(for: id)
      }
      cleanup = try await files.removeAll(for: id)
    } catch {
      throw SettlementFault.cleanup("\(error)")
    }
    do {
      let workspace = try await workspaceCleanup?.clean(
        id, ending: ending, processObserved: processObserved, containment: containment,
      ) ?? []
      return LaunchCleanup(notes: cleanup.notes + workspace, standing: cleanup.standing)
    } catch { throw SettlementFault.cleanup("\(error)") }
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

  func claimed() -> Ending? {
    durable ?? reserved
  }

  func settled() async throws(SettlementFault) -> Ending {
    if let result {
      return try result.get()
    }
    let result = await withCheckedContinuation { waiter in
      waiters.append(waiter)
      waiterParked()
    }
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
