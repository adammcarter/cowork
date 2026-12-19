import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

struct ProviderLaunch: LaunchHandle {
  let id: DispatchID
  let work: Task<Void, Never>
  let settlement: any Settling
  let attachment: Attachment?

  /// Stop WAITING on this dispatch, and touch nothing else.
  ///
  /// **Claiming the ending and closing the evidence path are TWO things.** The
  /// ending is made durable first, so a response still on its way cannot
  /// promote itself over it; the receive is then left to reach its own end,
  /// so the bytes that arrive a moment later are retained beneath that ending
  /// rather than lost with the handle. Get it the other way round and the
  /// failure is silent — an ending that is correct, over a transcript missing
  /// what cowork actually received.
  ///
  /// It also means what it says: cowork stopped waiting. Nothing here claims
  /// the provider stopped generating, billing or logging.
  func cancel() async {
    _ = try? await settlement.decide(
      Ending(state: .cancelled, at: Date(), reason: "cancelled.requested"),
    )
    await work.value
  }

  func settled() async throws(SettlementFault) -> Ending {
    await work.value
    return try await settlement.settled()
  }
}
