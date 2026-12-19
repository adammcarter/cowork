import CoworkContract
import CoworkRecords
import Foundation

public struct RetentionFixture: Sendable {
  public let root: TemporaryRoot
  public let records: FileRecordStore
  public let output: FileOutputStore
  public init(ceiling: Int? = nil) throws {
    try self.init(root: TemporaryRoot(), ceiling: ceiling)
  }

  /// The same fixture over a root somebody else owns — a daemon's records root,
  /// so planted history and real dispatches share one store.
  public init(root: TemporaryRoot, ceiling: Int? = nil) throws {
    self.root = root
    records = FileRecordStore(root: root.url)
    output = try FileOutputStore(
      root: root.url,
      ceilings: OutputCeilings(sealedBytesTotal: ceiling),
    )
  }

  public func put(
    _ number: Int,
    sealedAt: Date?,
    completion: Completion?,
  ) async throws -> DispatchID {
    let id = DaemonStage.id(number)
    let record = Record(
      id: id,
      backend: "c",
      intent: "retained history",
      origin: Origin(session: "s"),
      startedAt: Date(timeIntervalSince1970: 1),
      continuation: "continuation",
      ending: Ending(
        state: .succeeded,
        at: Date(timeIntervalSince1970: 2),
      ),
      completion: completion,
      launchFiles: [],
    )
    try await records.create(record)
    try await output.append(Data("transcript".utf8), to: .stdout, of: id)
    var ledger: [String: Any] = ["dropped": [:]]
    if let sealedAt {
      ledger["sealedAt"] = sealedAt.timeIntervalSinceReferenceDate
      ledger["sealedBytes"] = 10
    }
    try JSONSerialization.data(withJSONObject: ledger).write(to: root.url
      .appending(path: "dispatches/\(id.value)/output.json"))
    return id
  }
}
