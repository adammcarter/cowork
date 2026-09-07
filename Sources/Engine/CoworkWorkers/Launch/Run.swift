import CoworkRecords
import Foundation
import Synchronization

/// One launched worker: follows its events into the output store, settles it
/// when it ends, and stops it on cancel or timeout.
actor Run: LaunchHandle {
  nonisolated let id: DispatchID
  private let handle: any ProcessHandle
  private let settler: Settler
  private let output: any OutputStoring
  private var follower: Task<Void, Never>?
  private var timer: Task<Void, Never>?
  private let cancelled = Atomic<Bool>(false)

  init(id: DispatchID, handle: any ProcessHandle, settler: Settler, output: any OutputStoring) {
    self.id = id
    self.handle = handle
    self.settler = settler
    self.output = output
  }

  func follow(timeout: Duration?, clock: any Clock<Duration>) {
    follower = Task { [self] in
      for await event in handle.events {
        switch event {
        case let .output(stream, data):
          try? await output.append(data, to: stream, of: id)
        case let .exited(status):
          let state: DispatchState = status == 0 ? .succeeded : .failed
          await settler.settle(Ending(state: state, at: Date(), exitStatus: status))
        case let .signalled(signal):
          let state: DispatchState = cancelled.load(ordering: .acquiring) ? .cancelled : .failed
          await settler.settle(Ending(
            state: state,
            at: Date(),
            exitStatus: signal,
            reason: cancelled.load(ordering: .acquiring) ? "cancelled" : "signal \(signal)",
          ))
        }
      }
    }
    if let timeout {
      timer = Task { [self] in
        try? await clock.sleep(for: timeout)
        guard !Task.isCancelled, await !settler.isSettled else { return }
        await handle.stop(gracePeriod: .seconds(2))
        await settler.settle(Ending(
          state: .timedOut,
          at: Date(),
          reason: "timed out after \(timeout)",
        ))
      }
    }
  }

  func cancel() async {
    guard await !settler.isSettled else { return }
    cancelled.store(true, ordering: .releasing)
    timer?.cancel()
    await handle.stop(gracePeriod: .seconds(2))
    await settler.settle(Ending(state: .cancelled, at: Date(), reason: "cancelled"))
  }

  func settled() async -> Ending {
    await settler.settled()
  }
}
