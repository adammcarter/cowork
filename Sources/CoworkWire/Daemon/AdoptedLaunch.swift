import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation

/// A survivor has no pipes to recapture, but it does have an exit and a stop.
/// One observation task owns the knote. Cancellation joins it before returning,
/// and never treats a prewritten cancelled record as proof the process is gone.
actor AdoptedLaunch: LaunchHandle {
  nonisolated let id: DispatchID
  private let pid: Int32
  private let records: any RecordStoring
  private let observing: any ProcessObserving
  private let waiter = Waiter()
  private var observation: Task<Ending, Never>?
  private var cancellation: Task<Void, Never>?
  private var exited = false
  private var cancelling = false

  init(record: Record, pid: Int32, records: any RecordStoring, observing: any ProcessObserving) {
    id = record.id
    self.pid = pid
    self.records = records
    self.observing = observing
  }

  func follow() {
    guard observation == nil else { return }
    observation = Task {
      let result = await observing.exit(of: pid, as: waiter)
      return await ended(result)
    }
  }

  func settled() async -> Ending {
    follow()
    if let observation {
      let ending = await observation.value
      await cancellation?.value
      return ending
    }
    return Ending(state: .orphaned, at: Date(), reason: "process observation unavailable")
  }

  func cancel() async {
    if let cancellation {
      await cancellation.value
      return
    }
    follow()
    guard !exited else { return }
    cancelling = true
    // Foundation's workers lead their own group. Never signal a daemon's or
    // caller's inherited group when adopting a process that does not lead one.
    let group = getpgid(pid) == pid ? pid : nil
    let task = Task {
      _ = kill(pid, SIGTERM)
      // This is a grace timer, not a process poll. The kernel observation
      // settles independently; escalation cleans descendants even if pid exited.
      let escalation = Task {
        try? await Task.sleep(for: .seconds(2))
        if !self.exited {
          _ = kill(self.pid, SIGKILL)
        }
        if let group {
          _ = kill(-group, SIGKILL)
        }
      }
      _ = await self.observation?.value
      escalation.cancel()
      await escalation.value
    }
    cancellation = task
    await task.value
  }

  private func ended(_ ready: Ready) async -> Ending {
    exited = true
    let ending: Ending = switch ready {
    case let .exited(status):
      outcome(status)
    case .abandoned, .ready:
      Ending(state: .orphaned, at: Date(), reason: "could not observe adopted pid \(pid)")
    }
    do { try await records.end(id, with: ending) } catch {}
    return await (try? records.read(id))?.ending ?? ending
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
