import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers

/// Bound a wait's failure detail at the wire boundary. The daemon says a wait
/// that failed as its word before it is sent; this keeps the bound for any
/// answer that carries the failure itself. Persisted Record fields and
/// persisted wait outcomes remain exact data; they are never excerpts.
enum RegistryDiagnostics {
  static func bound(_ result: RegistryResult) -> RegistryResult {
    guard case let .waited(waited) = result else { return result }
    return .waited(bound(waited))
  }

  private static func bound(_ failure: RecordStoreFailure) -> RecordStoreFailure {
    switch failure {
    case let .unreadable(id, message): .unreadable(id, ClientExcerpt.of(message))
    case let .unwritable(id, message): .unwritable(id, ClientExcerpt.of(message))
    default: failure
    }
  }

  private static func bound(_ failure: OutputStoreFailure) -> OutputStoreFailure {
    switch failure {
    case let .unreadable(id, message): .unreadable(id, ClientExcerpt.of(message))
    case let .unwritable(id, message): .unwritable(id, ClientExcerpt.of(message))
    default: failure
    }
  }

  private static func bound(_ fault: SettlementFault) -> SettlementFault {
    switch fault {
    case let .ending(failure): .ending(bound(failure))
    case let .completion(failure): .completion(bound(failure))
    case let .output(failure): .output(bound(failure))
    case let .cleanup(message): .cleanup(ClientExcerpt.of(message))
    case .persisted: fault
    }
  }

  private static func bound(_ waited: Waited) -> Waited {
    switch waited {
    case let .recordUnreadable(failure): .recordUnreadable(bound(failure))
    case let .settlementFault(fault): .settlementFault(bound(fault))
    default: waited
    }
  }
}
