import CoworkRecords

public struct MemoryLegacyRecordReader: LegacyRecordReading {
  private let records: [Record]
  public init(_ records: [Record]) {
    self.records = records
  }

  public func read(_ id: DispatchID) -> Record? {
    records.first { $0.id == id }
  }

  public func inventory() -> RecordInventory {
    RecordInventory(records: records)
  }
}
