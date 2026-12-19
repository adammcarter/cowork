import CoworkRecords
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation

/// A survivor retains kernel-written stream files when explicitly detached.
/// Its ordinary settlement finalizes those files after observing the ending.
/// One observation task owns the knote. Cancellation joins it before returning,
/// and never treats a prewritten cancelled record as proof the process is gone.
actor AdoptedLaunch: LaunchHandle {
  nonisolated let id: DispatchID
  private let pid: Int32
  private let settlement: any Settling
  private let observing: any ProcessObserving
  private let identifying: any ProcessIdentifying
  private let signalling: any ProcessSignalling
  private let birth: ProcessStartTime?
  private let deadline: Date?
  private let clock: any Clock<Duration>
  private let wall: any WallClock
  private var timeout: Task<Void, Never>?
  private let waiter = Waiter()
  private var observation: Task<Void, Never>?
  private var finalization: Task<Void, Never>?
  private var cancellation: Task<Void, Never>?
  private var exited = false
  private var cancelling = false
  private var identityLost = false
  private var observationEnding: Ending?
  private var processObserved = false

  init(
    record: Record,
    pid: Int32,
    records: any RecordStoring,
    output: any OutputStoring,
    observing: any ProcessObserving,
    identifying: any ProcessIdentifying = SystemProcessIdentity(),
    signalling: any ProcessSignalling = SystemProcessSignals(),
    clock: any Clock<Duration> = ContinuousClock(),
    wall: any WallClock = SystemClock(),
    sealSecrets: Set<String> = [],
  ) {
    id = record.id
    self.pid = pid
    settlement = Settlements.recording(
      record.id,
      records: records,
      output: output,
      sealSecrets: sealSecrets,
      keptStream: KeptStreamJudge(record: record, secrets: sealSecrets),
    )
    self.observing = observing
    self.identifying = identifying
    self.signalling = signalling
    birth = record.processStartTime
    deadline = record.launchDeadline
    self.clock = clock
    self.wall = wall
  }

  func follow() {
    guard observation == nil else { return }
    observation = Task {
      let result = await observing.exit(of: pid, as: waiter)
      await ended(result)
    }
    if let deadline {
      timeout = Task {
        let remaining = await deadline.timeIntervalSince(wall.date)
        if remaining > 0 {
          do { try await clock.sleep(for: .seconds(remaining)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        await stop(with: .timedOut)
      }
    }
  }

  func settled() async throws(SettlementFault) -> Ending {
    follow()
    if finalization == nil {
      finalization = Task {
        await observation?.value
        timeout?.cancel()
        await timeout?.value
        await cancellation?.value
        if let ending = observationEnding {
          await settlement.settle(
            ending,
            processObserved: processObserved,
            notes: processObserved ? [] :
              ["process exit could not be verified; no signal authority"],
          )
        }
      }
    }
    return try await settlement.settled()
  }

  func cancel() async {
    await stop(with: .cancelled)
  }

  func sessionDetached() async {
    await stop(with: .cancelled, reason: "session detached")
  }

  private func stop(with state: DispatchState, reason: String? = nil) async {
    if let cancellation {
      await cancellation.value
      return
    }
    follow()
    guard !exited else { return }
    let task = Task {
      do throws(SettlementFault) {
        guard try await settlement.decide(Ending(
          state: state,
          at: wall.date,
          reason: reason ?? (state == .timedOut ? "original launch deadline expired" : "cancelled"),
        ))
        else { return }
      } catch {
        await settlement.fail(error)
        return
      }
      guard let birth, await identifying.startTime(of: pid) == birth else {
        await abandonIdentity()
        return
      }
      cancelling = true
      // Only a proven group leader grants authority over its group.
      let group = signalling.group(of: pid) == pid ? pid : nil
      signalling.send(SIGTERM, to: pid)
      // This is a grace timer, not a process poll. The kernel observation
      // settles independently; escalation cleans descendants even if pid exited.
      let escalation = Task { [clock] in
        try? await clock.sleep(for: .seconds(2))
        await self.escalate(group: group, birth: birth)
      }
      await self.observation?.value
      escalation.cancel()
      await escalation.value
    }
    cancellation = task
    await task.value
  }

  private func abandonIdentity() async {
    identityLost = true
    observation?.cancel()
    await observation?.value
  }

  private func escalate(group: Int32?, birth: ProcessStartTime) async {
    let current = await identifying.startTime(of: pid)
    // A pid nobody holds is the worker gone, not a stranger: its exit may be
    // seen and not yet handed over when the grace runs out, and calling that a
    // lost identity would throw the observed exit away.
    var gone = current == nil && exited
    if current == nil, !gone {
      gone = await identifying.isAbsent(pid)
    }
    guard current == birth || gone else {
      await abandonIdentity()
      return
    }
    if !exited, !gone {
      signalling.send(SIGKILL, to: pid)
    }
    if let group {
      signalling.send(SIGKILL, to: -group)
    }
  }

  private func ended(_ ready: Ready) async {
    exited = true
    let ending: Ending = if identityLost {
      Ending(
        state: .lost,
        at: Date(),
        reason: "worker process identity changed; no process signalled",
      )
    } else {
      switch ready {
      case let .exited(status):
        outcome(status)
      case .abandoned, .ready:
        Ending(state: .orphaned, at: Date(), reason: "could not observe adopted pid \(pid)")
      }
    }
    if case .exited = ready, !identityLost {
      processObserved = true
    }
    observationEnding = ending
  }

  private func outcome(_ status: Int32?) -> Ending {
    if cancelling {
      return Ending(state: .cancelled, at: Date(), reason: "cancelled")
    }
    guard let status else {
      return Ending(
        state: .orphaned,
        at: Date(),
        reason: "adopted process already exited; status unavailable",
      )
    }
    let signal = status & 0x7F
    let code = signal == 0 ? (status >> 8) & 0xFF : signal
    return Ending(
      state: signal == 0 && code == 0 ? .succeeded : .failed,
      at: Date(),
      exitStatus: code,
      reason: signal == 0 ? "adopted process exited" : "adopted process signal \(signal)",
    )
  }
}
