import CoworkContract

/// An enumeration preserves readable records and names each rejected neighbor.
public struct RecordInventory: Sendable {
  public let records: [Record]
  public let refusals: [RecordStoreFailure]

  public init(records: [Record], refusals: [RecordStoreFailure] = []) {
    self.records = records
    self.refusals = refusals
  }
}
