import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation

struct ProviderLaunch: LaunchHandle {
  let id: DispatchID
  let work: Task<Void, Never>
  let settlement: any Settling
  let attachment: Attachment?

  func cancel() async {
    if await (try? settlement.decide(Ending(state: .cancelled, at: Date()))) ==
      true
    {
      work.cancel()
    }
    await work.value
  }

  func settled() async throws(SettlementFault) -> Ending {
    await work.value
    return try await settlement.settled()
  }
}
