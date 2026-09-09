import CoworkFiles
import Foundation

/// Reads direct UUID directories without locks, markers, cleanup or process authority.
public struct FileLegacyRecordReader: LegacyRecordReading {
  public let root: URL
  public init(root: URL) {
    self.root = root
  }

  public func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record? {
    try snapshot(id)
  }

  func snapshot(_ id: DispatchID) throws(RecordStoreFailure) -> Record? {
    guard id.isLegacy else { return nil }
    let file = root.appending(path: id.value).appending(path: "record.json")
    do {
      guard let bytes = try TrustedRecordFile(
        url: file,
        inspecting: KernelFileStatus(),
        privateParent: false,
      ).read()
      else { return nil }
      return try JSONDecoder().decode(LegacyStoredRecord.self, from: bytes).record(expected: id)
    } catch let failure as RecordStoreFailure { throw failure } catch { throw .unreadable(
      id,
      "legacy record: \(error)",
    ) }
  }

  public func inventory() async throws(RecordStoreFailure) -> RecordInventory {
    let names: [String]
    do { names = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
    } catch CocoaError
      .fileReadNoSuchFile { return RecordInventory(records: []) } catch
    { throw .unreadable(
      nil,
      "could not enumerate legacy history: \(error)",
    ) }
    var records: [Record] = []
    var refusals: [RecordStoreFailure] = []
    for name in names {
      guard let id = DispatchID(name), id.isLegacy else { continue }
      do {
        if let record = try snapshot(id) {
          records.append(record)
        }
      } catch { refusals.append(error) }
    }
    return RecordInventory(
      records: records.sorted { ($0.startedAt, $0.id.value) < ($1.startedAt, $1.id.value) },
      refusals: refusals,
    )
  }
}
