import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers

/// Bound error diagnostics at the wire boundary. Persisted Record fields and
/// persisted wait outcomes remain exact data; they are never excerpts.
enum RegistryDiagnostics {
  static func bound(_ result: RegistryResult) -> RegistryResult {
    switch result {
    case let .conversationRefused(.storage(failure)):
      .conversationRefused(.storage(bound(failure)))
    case let .refused(.storage(failure)):
      .refused(.storage(bound(failure)))
    case let .waited(waited):
      .waited(bound(waited))
    case let .listed(token, records, next, refusals):
      .listed(token: token, records: records, nextOffset: next, refusals: refusals.map(bound))
    case let .tags(tags, refusals):
      .tags(tags, refusals: refusals.map(bound))
    case let .unavailable(message): .unavailable(ClientExcerpt.of(message))
    case let .malformed(message):
      .malformed(ClientExcerpt.of(message))
    default: result
    }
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
