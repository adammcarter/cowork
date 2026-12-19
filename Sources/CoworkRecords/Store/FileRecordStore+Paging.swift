import CoworkContract
import CoworkFiles
import Foundation

public extension FileRecordStore {
  func cursorSecret() async throws(RecordStoreFailure) -> Data {
    do { return try LedgerSecret(root: root).read() } catch { throw .unreadable(
      nil,
      "cursor secret unavailable: \(error)",
    ) }
  }

  func candidates(
    after: RecordKey?,
    limit: Int,
  ) async throws(RecordStoreFailure) -> RecordCandidates {
    guard limit > 0 else { throw .unreadable(nil, "invalid candidate limit") }
    let directory = root.appending(path: "dispatches")
    var keys: [RecordKey] = []
    do {
      try RecordDirectoryNames(url: directory).visit { name in
        guard let id = DispatchID(name), !id.isLegacy else { return }
        let key = order(id, directory: directory.appending(path: name))
        guard after.map({ key > $0 }) ?? true else { return }
        if keys.count > limit, let last = keys.last, key >= last {
          return
        }
        let position = keys.firstIndex { $0 > key } ?? keys.endIndex
        keys.insert(key, at: position)
        if keys.count > limit, keys.count - limit > 1 {
          keys.removeLast()
        }
      }
    } catch { throw .unreadable(nil, "could not enumerate records: \(error)") }
    let more = keys.count > limit
    if more {
      keys.removeLast()
    }
    return try await decode(keys, more: more)
  }

  private func decode(
    _ keys: [RecordKey],
    more: Bool,
  ) async throws(RecordStoreFailure) -> RecordCandidates {
    var found: [Record] = []
    var refusals: [RecordStoreFailure] = []
    for key in keys {
      do {
        if let record = try await read(key.id) {
          found.append(record)
        } else {
          refusals.append(.notFound(key.id))
        }
      } catch { refusals.append(error) }
    }
    return RecordCandidates(records: found, refusals: refusals, next: more ? keys.last : nil)
  }
}

private extension FileRecordStore {
  func order(_ id: DispatchID, directory: URL) -> RecordKey {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = RecordDates.decoding
    if let bytes = try? TrustedRecordFile(
      url: directory.appending(path: "order.json"),
      inspecting: KernelFileStatus(),
    ).read(),
      let key = try? decoder.decode(RecordKey.self, from: bytes), key.id == id
    {
      return key
    }
    if let bytes = try? TrustedRecordFile(
      url: directory.appending(path: "record.json"),
      inspecting: KernelFileStatus(),
    ).read(),
      let order = try? decoder.decode(RecordOrder.self, from: bytes)
    {
      return RecordKey(startedAt: order.startedAt, id: id)
    }
    return RecordKey(startedAt: .distantPast, id: id)
  }
}
