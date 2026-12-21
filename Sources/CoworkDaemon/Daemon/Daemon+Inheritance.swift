import CoworkBackends
import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation

extension Daemon {
  /// THE WORKERS THIS DAEMON INHERITED.
  ///
  /// It holds both serving locks. A per-record claim distinguishes an abandoned
  /// worker from one still owned by a retiring predecessor. Only abandoned
  /// claims are inherited; the predecessor keeps settling its own workers. Taken on BEFORE the first session may
  /// attach and before the retirement watch can run, so a daemon asked to
  /// retire before anybody connects still counts the worker it adopted. A
  /// daemon that retired out from under an inherited worker would be killing
  /// work that had just survived one death.
  func inherit() async throws {
    let inventory = try await records.inventory()
    for refusal in inventory.refusals {
      await failures.report(refusal)
    }
    await attachments.refusedInheritance(inventory.refusals)
    for record in try await records.uncompleted() {
      do { try await ownership.claim(record.id) } catch {
        if case .alreadyServed = error {
          await ownership.postpone(record.id)
          continue
        }
        throw error
      }
      try await adoptClaimed(record.id)
    }
  }

  func retryInheritance() async throws {
    var firstFailure: (any Error)?
    // A record skipped while its predecessor held custody remains unfinished
    // work on every tick, including when that predecessor had chosen an ending.
    for record in try await records.uncompleted() {
      guard await !attachments.stopping else { return }
      guard await attachments.holding(record.id) == nil else { continue }
      // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#one-bad-record
      do {
        try await ownership.claim(record.id)
        try await adoptClaimed(record.id)
      } catch LockRefusal.alreadyServed {
        await ownership.postpone(record.id)
      } catch {
        // A claim kept over a record that could not be read would look like
        // another daemon's from then on. The records after it are still tried.
        await ownership.release(record.id)
        firstFailure = firstFailure ?? error
      }
      // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#one-bad-record
    }
    if let firstFailure {
      throw firstFailure
    }
  }

  private func adoptClaimed(_ id: DispatchID) async throws {
    // A predecessor may have settled between enumeration and claim acquisition.
    guard let record = try await records.read(id), !record.id.isLegacy, record.completion == nil,
          await attachments.reserveInheritance(record)
    else {
      await ownership.release(id)
      return
    }
    guard let pid = record.pid, pid > 1 else {
      await lost(record, provenGone: false)
      return
    }
    guard let birth = record.processStartTime else {
      await lost(record, provenGone: identifying.isAbsent(pid))
      return
    }
    let current = await identifying.startTime(of: pid)
    guard current == birth else {
      // @use-case:daemon.inheritance.process-birth-identity-gates-adoption#proven-gone
      // Another process holding the pid proves this one gone as surely as no
      // process holding it does. An identity that cannot be read proves nothing:
      // the worker may still be writing the stream.
      let gone = if current != nil {
        true
      } else {
        await identifying.isAbsent(pid)
      }
      // @use-case:end daemon.inheritance.process-birth-identity-gates-adoption#proven-gone
      await lost(record, provenGone: gone)
      return
    }
    let sealSecrets = await sealSecrets(for: record)
    let handle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: records,
      output: output,
      observing: observing,
      identifying: identifying,
      signalling: signalling,
      clock: clock,
      wall: wall,
      sealSecrets: sealSecrets,
      surveying: surveying,
    )
    await handle.follow()
    await attachments.launched(HeldDispatch(record: record, handle: handle))
    Task {
      // @use-case:daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#attached-orphans-are-stopped
      // A piped worker's reader went with its daemon; it is stopped only once
      // its identity was proven, and only when its record says it was piped.
      if record.isPipeFed {
        await handle.orphan()
      } else if record.ending?.state == .cancelled || record.ending?.state == .timedOut {
        await handle.cancel()
      }
      // @use-case:end daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once#attached-orphans-are-stopped
      await finishInherited(handle)
    }
  }

  private func lost(_ record: Record, provenGone: Bool) async {
    let sealSecrets = await sealSecrets(for: record)
    let handle = LostLaunch(
      record: record,
      records: records,
      output: output,
      sealSecrets: sealSecrets,
      provenGone: provenGone,
    )
    await attachments.launched(HeldDispatch(record: record, handle: handle))
    await finishInherited(handle)
  }

  private func finishInherited(_ handle: any LaunchHandle) async {
    await finish(handle)
    if let completed = try? await records.read(handle.id)?.completion {
      for note in completed.notes {
        await attachments.noteInheritance("cowork: dispatch \(handle.id.value): \(note)")
      }
    }
  }

  /// ONCE, at startup, after inheritance has adopted or lost every worker this
  /// daemon can account for, and before anything is served. What is left in the
  /// standing tree at that point belongs to a dispatch that is completed or has
  /// no record at all; a live dispatch's carrier is not residue and is left.
  func reconcileStandingCarriers() async {
    let notes = await StandingReconciliation(
      root: URL(filePath: recordsPath),
      records: records,
    ).reconcile()
    for note in notes {
      await attachments.noteInheritance(note)
    }
  }

  /// ONCE, at startup, at the same point in the daemon's life this used to run
  /// at in a session's: a machine that comes back after a fortnight off has a
  /// root full of expired transcripts and no seal coming. Once per session
  /// would be a sweep running beside somebody's live launches.
  func sweepByAge() async {
    await OutputRetention(records: records, output: output).sweep(before: retentionCutoff())
  }

  /// The instant a sealed transcript is older than, read afresh every time so a
  /// reloaded `ttl_seconds` takes effect without a restart. Shared by the
  /// startup pass and by every seal, because one age rule is the whole point.
  func retentionCutoff() async -> Date {
    let now = await wall.date
    let seconds = await lastGood.current?.retention.ttlSeconds.map(Double.init) ?? keeping.inSeconds
    return now.addingTimeInterval(-seconds)
  }

  /// Release placeholder holdings only when durable completion is available.
  /// Pending launches and an active stop retain their joined lifecycle paths.
  func reapCompleted() async {
    guard await !attachments.stopping else { return }
    guard let all = try? await records.list() else { return }
    let completed = Set(all.filter { $0.completion != nil }.map(\.id))
    for dispatch in await attachments.everything
      where dispatch.handle == nil && completed.contains(dispatch.id)
    {
      guard await !attachments.stopping,
            await !attachments.isLaunching(dispatch.id) else { continue }
      await finished(dispatch.id)
    }
  }
}

extension Daemon {
  /// What a successor can still redact from an adopted worker's kernel
  /// streams: the credential values the current configuration names for the
  /// record's row and its fronted provider, resolved from the credential file.
  /// The session that launched it is gone with its environment, so a value that
  /// lived only there is not recoverable here and is said nowhere.
  func sealSecrets(for record: Record) async -> Set<String> {
    guard let configuration = await lastGood.current else { return [] }
    let credentials = ResolvedCredentials(file: credentialFile, environment: [:])
    var references: [CredentialReference] = []
    if let provider = record.launchFacts?.provider,
       let reference = configuration.providers[provider]?.credential
    {
      references.append(reference)
    }
    if let reference = configuration.clis[record.backend]?.credential {
      references.append(reference)
    }
    return Set(references.compactMap { try? credentials.value(for: $0) })
  }
}
