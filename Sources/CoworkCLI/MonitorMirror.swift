import CoworkRecords
import CoworkToolKit
import Foundation

/// Per invocation echo budget; polling never rereads already emitted bytes.
struct MonitorMirror {
  private var offsets: [String: Int] = [:]
  private var echoed: [String: Int] = [:]
  let ceiling: Int

  init(ceiling: Int = 1024 * 1024) {
    self.ceiling = max(0, ceiling)
  }

  mutating func follow(
    _ record: Record,
    source: any MonitorReading,
    events: MonitorEvents,
    enabled: Bool,
  ) async throws {
    guard enabled, !record.id.isLegacy else { return }
    // The channels the worker itself wrote. A transcript is cowork's own copy
    // of one of them, and echoing it would report every byte twice.
    for stream in WorkerStream.pipes {
      let key = record.id.value + "/" + stream.rawValue
      repeat {
        let remaining = ceiling - (echoed[key] ?? 0)
        guard remaining > 0 else { break }
        let page = try await source.tail(
          stream,
          of: record.id,
          after: offsets[key] ?? 0,
          limit: min(16384, remaining),
        )
        offsets[key] = page.droppedBytes + page.bytes.count
        guard !page.bytes.isEmpty else { break }
        echoed[key, default: 0] += page.bytes.count
        try await events.emit([
          "event": "output",
          "id": .string(record.id.value),
          "source": .string(stream.rawValue),
          "offset": .integer(Int64(page.droppedBytes)),
          "byte-count": .integer(Int64(page.bytes.count)),
          "text": .string(String(decoding: page.bytes, as: UTF8.self)),
        ])
      } while record.completion != nil
    }
  }
}
