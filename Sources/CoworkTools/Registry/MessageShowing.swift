import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import Foundation

struct MessageShowing: ShowingMessages {
  let daemon: any DaemonCalling
  func showed(id: DispatchID, count: Int) async throws -> RegistryResult {
    guard count >= 0 else { throw ToolFailure(
      .showedNegativeCount,
      "observed count must be nonnegative",
    ) }
    return try await daemon.call(.showed(request: UUID().uuidString, id: id, count: count))
  }
}
