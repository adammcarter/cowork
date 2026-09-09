import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation

/// The standalone probe cannot import Swift Testing's runtime through TestSupport.
actor ProbeDaemon: DaemonCalling {
  func attach(_ hello: SessionHello) -> Greeting {
    .serving(notes: [], resuming: [])
  }

  func call(_ ask: SessionAsk) -> RegistryResult {
    switch ask {
    case let .status(_, spelling):
      guard let id = DispatchID(spelling) else { return .refused(.invalidID) }
      return .status(Record(
        id: id,
        backend: "probe",
        intent: "Prove stdio",
        origin: Origin(session: "probe"),
        startedAt: Date(),
      ))
    case .conversationStatus: return .conversationRefused(.notConversation)
    default: return .malformed("Only status is scripted in this probe")
    }
  }

  func close() {}
}
