import CoworkRecords
import Foundation

/// One launched worker. Settlement follows consumption of the stream and any
/// process-group stop; no producer completion can seal ahead of the follower.
actor Run: LaunchHandle, ConversationInput {
  nonisolated let id: DispatchID
  private let handle: any ProcessHandle
  private let settler: Settler
  private let output: any OutputStoring
  private var follower: Task<Void, Never>?
  private var timer: Task<Void, Never>?
  private var stopping: Task<Void, Never>?
  private var outputFault: OutputStoreFailure?
  private var stopFailed = false

  init(id: DispatchID, handle: any ProcessHandle, settler: Settler, output: any OutputStoring) {
    self.id = id
    self.handle = handle
    self.settler = settler
    self.output = output
  }

  func follow(timeout: Duration?, clock: any Clock<Duration>) {
    guard follower == nil else { return }
    follower = Task { await consume() }
    if let timeout {
      timer = Task {
        try? await clock.sleep(for: timeout)
        guard !Task.isCancelled else { return }
        await stop(with: Ending(
          state: .timedOut,
          at: Date(),
          reason: "timed out after \(timeout)",
        ))
      }
    }
  }

  private func consume() async {
    var ending: Ending?
    for await event in handle.events {
      switch event {
      case let .output(stream, data):
        do { try await output.append(data, to: stream, of: id) } catch {
          if outputFault == nil {
            outputFault = error
          }
        }
      case .exited, .signalled:
        if ending == nil {
          ending = Self.ending(event)
          if let ending {
            _ = await settler.reserve(ending)
          }
        }
        timer?.cancel()
      }
    }
    await stopping?.value
    if let ending {
      await settler.settle(ending, outputFault: outputFault)
    }
  }

  private static func ending(_ event: ProcessEvent) -> Ending? {
    switch event {
    case let .exited(status):
      Ending(state: status == 0 ? .succeeded : .failed, at: Date(), exitStatus: status)
    case let .signalled(signal):
      Ending(state: .failed, at: Date(), exitStatus: signal, reason: "signal \(signal)")
    case .output:
      nil
    }
  }

  func send(_ frame: ConversationFrame) async throws(InputFailure) {
    guard let input = handle as? any ConversationInput else { throw .closed }
    try await input.send(frame)
  }

  func closeInput() async {
    await (handle as? any ConversationInput)?.closeInput()
  }

  func cancel() async {
    timer?.cancel()
    await stop(with: Ending(state: .cancelled, at: Date(), reason: "cancelled"))
  }

  private func stop(with ending: Ending) async {
    if let stopping {
      await stopping.value
    } else {
      // Install the join before the first suspension, including reservation.
      let stopping = Task {
        do throws(SettlementFault) {
          guard try await settler.decide(ending) else { return }
          await handle.stop(gracePeriod: .seconds(2))
        } catch {
          stopFailed = true
          await settler.fail(error)
        }
      }
      self.stopping = stopping
      await stopping.value
    }
    guard !stopFailed else { return }
    await follower?.value
    await settler.settle(ending, outputFault: outputFault)
  }

  func settled() async throws(SettlementFault) -> Ending {
    // The settlement gate itself joins the consumer and signal path; a failed
    // decision write must still be answerable while the worker remains live.
    try await settler.settled()
  }
}
