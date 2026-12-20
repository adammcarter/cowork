import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

struct ProviderLaunch: LaunchHandle {
  /// How long a cancellation waits for an answer already on its way before
  /// it tears the receive down.
  ///
  /// A constant, not a setting. It bounds how long the cancel tool and the
  /// daemon's stop wait on a dispatch cowork has already stopped waiting
  /// for, which is cowork's own promise to its caller and not a choice about
  /// any one backend; a provider still generating is not hurried by it. Five
  /// seconds keeps a cancel and a stop prompt and is ample for a response
  /// whose bytes are already arriving, which is the only answer it exists to
  /// keep. A stall longer than this was never going to land as a late answer.
  static let lateAnswerGrace: Duration = .seconds(5)

  let id: DispatchID
  let work: Task<Void, Never>
  let settlement: any Settling
  let attachment: Attachment?
  let clock: any Clock<Duration>

  /// Stop WAITING on this dispatch, and touch nothing else.
  ///
  /// **Claiming the ending and closing the evidence path are TWO things.** The
  /// ending is made durable first, so a response still on its way cannot
  /// promote itself over it; the receive is then given `lateAnswerGrace` to
  /// reach its own end, so the bytes that arrive a moment later are retained
  /// beneath that ending rather than lost with the handle. Get it the other
  /// way round and the failure is silent — an ending that is correct, over a
  /// transcript missing what cowork actually received.
  ///
  /// The grace is a bound, not a hope: a backend that sent a status line and
  /// went quiet would otherwise hold this call, the cancel tool and the
  /// daemon's stop for as long as it liked. Past the grace the receive is
  /// cancelled and the dispatch settles beneath the ending that already stood.
  ///
  /// It also means what it says: cowork stopped waiting. Nothing here claims
  /// the provider stopped generating, billing or logging.
  func cancel() async {
    _ = try? await settlement.decide(
      Ending(state: .cancelled, at: Date(), reason: "cancelled.requested"),
    )
    await letTheAnswerLandOrTearDown()
  }

  func settled() async throws(SettlementFault) -> Ending {
    await work.value
    return try await settlement.settled()
  }

  /// Waits for the receive for at most the grace, then cancels it and waits
  /// for it to unwind, which a cancelled receive does at once.
  ///
  /// A caller cancelled during the grace cuts it short the same way: the
  /// grace is for an answer someone is still waiting to keep, and a caller
  /// that has gone is not. Counting its cancellation as the answer landing
  /// would leave this waiting on a receive nothing will ever cancel.
  private func letTheAnswerLandOrTearDown() async {
    let work = work
    let clock = clock
    await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        await work.value
        return true
      }
      group.addTask {
        try? await clock.sleep(for: Self.lateAnswerGrace)
        return false
      }
      let landed = await group.next() ?? true
      if !landed {
        work.cancel()
      }
      group.cancelAll()
    }
  }
}
