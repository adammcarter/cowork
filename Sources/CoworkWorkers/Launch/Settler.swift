import CoworkContract
import CoworkFailures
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
  /// Reads the answer out of a stream no capture saw. Nil for a launch whose
  /// bytes passed through its own capture.
  private var keptStream: (any KeptStreamJudging)?
  /// What the kept stream said when it was read, kept so a stop's read is the
  /// only walk of the file: settlement reuses it rather than reading again.
  private var keptJudgement: KeptJudgement?
  private var reserved: Ending?
  /// Added to the completion only when settlement lands beneath a stop.
  private var beneathAStop: [String] = []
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
    keptStream: (any KeptStreamJudging)? = nil,
    waiterParked: @escaping @Sendable () -> Void = {},
  ) {
    self.keptStream = keptStream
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

  /// Said by a launch whose worker writes its stream past cowork, so the
  /// ending is judged from what was kept before it is written.
  func judgeKeptStream(using judge: any KeptStreamJudging) {
    keptStream = judge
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
    // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#kept-stream-read-before-a-stop
    // An attached pipe has been read up to the stop; a kept stream is read now,
    // so its denials and continuation land before the ending closes the record.
    // The stop's own ending stands whatever the stream would have judged.
    _ = try await judgedFromKeptStream(ending)
    // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#kept-stream-read-before-a-stop
    let chosen = try await record(ending)
    reserved = chosen
    // An orphaned stop is a stop too: an attached worker whose reader died with
    // its daemon is signalled once that ending is durable.
    return [.cancelled, .timedOut, .failed, .orphaned].contains(chosen.state)
  }

  func fail(_ fault: SettlementFault) async {
    guard !persisting, result == nil else { return }
    persisting = true
    await keep(fault)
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
    await watching?.settling(id)
    let finished: Result<Ending, SettlementFault>
    do throws(SettlementFault) {
      // Read once: the ending written and the claims beside it are judged
      // against the same standing stop, never against two readings of it.
      let standing = reserved
      let stopStood = standing.map { [.cancelled, .timedOut].contains($0.state) } ?? false
      let ending = try await judgedFromKeptStream(standing ?? proposed)
      reserved = ending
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
            notes: notes + (stopStood ? beneathAStop : []) + launchCleanup.notes,
            standingCleanup: launchCleanup.standing,
          ),
        )
      } catch { throw SettlementFault.completion(error) }
      finished = .success(recorded)
    } catch {
      await keep(error)
      finished = .failure(error)
    }
    await publish(finished)
  }

  // @use-case:workers.detached.a-detached-worker-ends-with-its-answer#kept-stream-judged
  // @use-case:daemon.inheritance.an-adopted-worker-ends-with-its-answer#kept-stream-judged
  /// The ending a kept stream justifies, and the continuation it named, read
  /// before anything is written: the record is ended once, with its answer.
  /// An ending already durable (a stop the daemon chose) still stands, but the
  /// continuation is kept either way, as an attached worker's would be.
  private func judgedFromKeptStream(_ ending: Ending) async throws(SettlementFault) -> Ending {
    guard let keptStream else { return ending }
    if let keptJudgement {
      return durable == nil ? keptJudgement.ending : ending
    }
    let judged = await keptStream.judge(ending, of: id, keptIn: output)
    keptJudgement = judged
    await records.publish(judged.denials, for: id)
    if let continuation = judged.continuation {
      do { try await records.continueWith(continuation, for: id) } catch {
        throw .completion(error)
      }
    }
    return durable == nil ? judged.ending : ending
  }

  // @use-case:end daemon.inheritance.an-adopted-worker-ends-with-its-answer#kept-stream-judged
  // @use-case:end workers.detached.a-detached-worker-ends-with-its-answer#kept-stream-judged

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#settlement-fault-stored
  /// Keeps a fault on the record as its word, with its text beside it for the
  /// command line, so a client reading the record is served the word.
  private func keep(_ fault: SettlementFault) async {
    try? await records.fault(id, because: fault.word.text, detail: fault.description)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#settlement-fault-stored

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

  func whenBeneathAStop(_ notes: [String]) {
    beneathAStop = notes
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
