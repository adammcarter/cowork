import CoworkRecords
import CoworkToolKit

/// What the monitor claims about a dispatch before it has read a byte of it:
/// which dispatch, which backend its record names, and whether a bound is in
/// force. A closed set, stated once per dispatch.
///
/// Closed because the monitor opens the records root and never the
/// configuration, so it cannot know how a backend behaves; a fourth key would
/// be a claim it has read nothing to entitle it to. The backend is a caller's
/// text, so it is stated inside a framed value and never as a line of its own.
struct MonitorHeader {
  let bound: Double?
  private var stated: Set<DispatchID> = []

  init(bound: Double?) {
    self.bound = bound
  }

  mutating func state(_ record: Record, events: MonitorEvents) async throws {
    guard stated.insert(record.id).inserted else { return }
    try await events.emit([
      "event": "header",
      "dispatch": .string(record.id.value),
      "backend": .string(record.backend),
      "bound": .string(bound.map { "\($0)s" } ?? "none"),
    ])
  }
}
