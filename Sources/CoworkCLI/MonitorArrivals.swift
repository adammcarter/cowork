import CoworkRecords
import CoworkToolKit

/// What each of a worker's two channels has received, counted per channel.
///
/// An arrival is a poll on which THAT channel's transcript grew. A count shared
/// between the channels would move on stdout's bytes while stderr sat silent,
/// which is worse than no count at all; and a build that watched one descriptor
/// would call a worker that speaks only on stderr silent for its whole run.
///
/// Two absences are told apart here and never spelled as each other. A worker
/// that has written nothing is normal and is SAID so, because a reader should
/// not have to read an omission. A transcript cowork cannot read is cowork's
/// own fault, is said in cowork's own words, and makes no claim about the
/// worker — quiet is a claim about the WORKER and its only evidence is bytes
/// read.
struct MonitorArrivals {
  private var read: [String: Int] = [:]
  private var arrivals: [String: Int] = [:]

  mutating func observe(
    _ record: Record,
    source: any MonitorReading,
    events: MonitorEvents,
  ) async throws {
    var written = 0
    var faulted = false
    // As the mirror: the worker's own two channels, never cowork's copy.
    for stream in WorkerStream.pipes {
      let key = record.id.value + "/" + stream.rawValue
      guard let size = try await size(stream, of: record, source: source, events: events) else {
        faulted = true
        continue
      }
      if size > read[key] ?? 0 {
        arrivals[key, default: 0] += 1
        read[key] = size
      }
      written += size
      try await events.emit([
        "event": "output",
        "id": .string(record.id.value),
        "source": .string(stream.rawValue),
        "bytes": .integer(Int64(size)),
        "arrivals": .integer(Int64(arrivals[key] ?? 0)),
      ])
    }
    guard !faulted, written == 0 else { return }
    try await events.emit([
      "event": "no-output-yet",
      "id": .string(record.id.value),
      "detail": "the worker has written nothing on either channel yet; cowork read both",
    ])
  }

  /// How much the channel has received, or nil once the fault has been said.
  private func size(
    _ stream: WorkerStream,
    of record: Record,
    source: any MonitorReading,
    events: MonitorEvents,
  ) async throws -> Int? {
    do {
      return try await source.size(stream, of: record.id)
    } catch {
      try await events.emit([
        "event": "store-fault",
        "id": .string(record.id.value),
        "source": .string(stream.rawValue),
        "detail": .string("cowork could not read its own transcript for this channel; "
          + "this says nothing about the worker"),
        "error": .string("\(error)"),
      ])
      return nil
    }
  }
}
