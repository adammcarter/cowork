import CoworkRecords

public enum LedgerFailure: Error, Equatable, Sendable {
  case invalidID
  case notFound(DispatchID)
  case storage(RecordStoreFailure)
  case invalidLimit
  case invalidOffset
}
