import CoworkRecords
import Foundation

/// One launched worker: follows its events into the output store, settles it
/// when it ends, and stops it on cancel or timeout.
actor Run: LaunchHandle {
  nonisolated let id: DispatchID
  private let handle: any ProcessHandle
  private let settler: Settler
  private let output: any OutputStoring
  private var follower: Task<Void, Never>?
  private var timer: Task<Void, Never>?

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
          timer?.cancel()
        case let .signalled(signal):
          await settler.settle(Ending(
            state: .failed,
            at: Date(),
            exitStatus: signal,
            reason: "signal \(signal)",
          ))
          timer?.cancel()
        }
      }
    }
    if let timeout {
      timer = Task { [self] in
        try? await clock.sleep(for: timeout)
        guard !Task.isCancelled else { return }
        let ending = Ending(
          state: .timedOut,
          at: Date(),
          reason: "timed out after \(timeout)",
        )
        guard await settler.reserve(ending) else { return }
        await handle.stop(gracePeriod: .seconds(2))
        await settler.settle(ending)
      }
    }
  }

  func cancel() async {
    let ending = Ending(state: .cancelled, at: Date(), reason: "cancelled")
    guard await settler.reserve(ending) else { return }
    timer?.cancel()
    await handle.stop(gracePeriod: .seconds(2))
    await settler.settle(ending)
  }

  func settled() async throws(SettlementFault) -> Ending {
    try await settler.settled()
  }
}
