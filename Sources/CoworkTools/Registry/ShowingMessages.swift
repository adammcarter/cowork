import CoworkDaemon
import CoworkRecords
import CoworkTransport

/// Call only after the renderer observed these messages. Read tools never invoke it.
public protocol ShowingMessages: Sendable {
  func showed(id: DispatchID, count: Int) async throws -> RegistryResult
}

public func showedMessages(daemon: any DaemonCalling) -> any ShowingMessages {
  MessageShowing(daemon: daemon)
}
