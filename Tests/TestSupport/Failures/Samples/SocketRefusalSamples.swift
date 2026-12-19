import CoworkFailures
import CoworkTransport

/// Every case of SocketRefusal, built with a detail.
public enum SocketRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case pathTooLongForASocket, theDirectoryIsNotOurs, couldNotMakeTheDirectory,
         couldNotTakeTheAddress, couldNotAccept, theAdmissionQueueIsFull, connectionRefused
  }

  public static func kind(of failure: SocketRefusal) -> Kind {
    switch failure {
    case .pathTooLongForASocket: .pathTooLongForASocket
    case .theDirectoryIsNotOurs: .theDirectoryIsNotOurs
    case .couldNotMakeTheDirectory: .couldNotMakeTheDirectory
    case .couldNotTakeTheAddress: .couldNotTakeTheAddress
    case .couldNotAccept: .couldNotAccept
    case .theAdmissionQueueIsFull: .theAdmissionQueueIsFull
    case .connectionRefused: .connectionRefused
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SocketRefusal {
    switch kind {
    case .pathTooLongForASocket: .pathTooLongForASocket(detail, ceiling: 104)
    case .theDirectoryIsNotOurs: .theDirectoryIsNotOurs(detail, mode: 0o755)
    case .couldNotMakeTheDirectory: .couldNotMakeTheDirectory(detail, reason: detail)
    case .couldNotTakeTheAddress: .couldNotTakeTheAddress(detail, reason: detail)
    case .couldNotAccept: .couldNotAccept(reason: detail)
    case .theAdmissionQueueIsFull: .theAdmissionQueueIsFull(limit: 1, count: 2)
    case .connectionRefused: .connectionRefused(reason: detail, count: 1)
    }
  }
}
