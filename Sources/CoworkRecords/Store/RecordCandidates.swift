import CoworkContract

public struct RecordCandidates: Sendable {
  public let records: [Record]
  public let refusals: [RecordStoreFailure]
  public let next: RecordKey?
  public init(records: [Record], refusals: [RecordStoreFailure], next: RecordKey?) {
    self.records = records
    self.refusals = refusals
    self.next = next
  }
}
