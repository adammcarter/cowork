import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation

public struct RecordMonitor<Time: Clock>: Sendable where Time.Duration == Duration {
  let source: any MonitorReading
  let output: any MonitorWriting
  let clock: Time
  public init(source: any MonitorReading, output: any MonitorWriting, clock: Time) {
    self.source = source
    self.output = output
    self.clock = clock
  }

  public func run(
    tokens: [String],
    session: String?,
    bound: Double?,
    every: Double,
    rendering: MonitorRendering,
  ) async throws -> Int32 {
    let include = rendering.include
    let json = rendering.json
    let mirroring = include.split(separator: ",").contains("mirror")
    guard let ids = try await resolve(tokens) else { return 66 }
    let start = clock.now
    let events = MonitorEvents(output: output, json: json, start: ContinuousClock().now)
    try await events.emit([
      "event": "header",
      "message": "Watch to the ending; do not filter this stream.",
    ])
    var next = start
    var finished: Set<DispatchID> = []
    var failed = false
    var observations = MonitorObservations()
    var mirror = MonitorMirror()
    while true {
      try Task.checkCancellation()
      let records = try await source.records(session: session, ids: ids)
      for record in records where !finished.contains(record.id) {
        try await mirror.follow(record, source: source, events: events, enabled: mirroring)
        if try await observations.observe(record, events: events), bound != nil {
          return 76
        }
        if record.completion != nil || record.id.isLegacy, let ending = record.ending {
          if record.id.isLegacy {
            try await progress(record, include: include, events: events)
          }
          try await state(record, ending: true, events: events)
          finished.insert(record.id)
          failed = failed || ending.state != .succeeded
        } else if clock.now >= next {
          try await progress(record, include: include, events: events)
        }
      }
      if !records.isEmpty,
         records.allSatisfy({ finished.contains($0.id) })
      {
        return failed ? 1 : 0
      }
      if let bound, start.duration(to: clock.now) >= .seconds(bound) {
        return 75
      }
      if clock.now >= next {
        next = clock.now.advanced(by: .seconds(every))
      }
      try await clock.sleep(for: .milliseconds(100))
    }
  }

  private func resolve(_ tokens: [String]) async throws -> [DispatchID]? {
    var ids: [DispatchID] = []
    for token in tokens {
      guard let id = try await source.resolve(token) else {
        try await output
          .line(
            "monitor: no dispatch is indexed under this token — "
              + "it names nothing to watch: \(escaped(token))",
          )
        return nil
      }
      ids.append(id)
    }
    return ids
  }

  private func progress(_ record: Record, include: String, events: MonitorEvents) async throws {
    let facts = include.split(separator: ",")
    if facts.contains("state") {
      try await state(record, ending: false, events: events)
    }
    if facts.contains("output") {
      try await observeOutput(record, events: events)
    }
  }

  private func observeOutput(_ record: Record, events: MonitorEvents) async throws {
    do {
      let count = try await source.bytes(record.id)
      try await events.emit([
        "event": "output", "id": .string(record.id.value), "bytes": .integer(Int64(count)),
      ])
    } catch {
      guard record.id.isLegacy else { throw error }
      try await events.emit([
        "event": "output", "id": .string(record.id.value), "available": false,
        "reason": .string("\(error)"),
      ])
    }
  }

  private func state(_ record: Record, ending: Bool, events: MonitorEvents) async throws {
    try await events.emit([
      "event": .string(ending ? "ending" : "state"),
      "id": .string(record.id.value),
      "state": .string(record.state.rawValue),
      "completed": .bool(record.completion != nil),
      "evidence": .string(record.id.isLegacy
        ? (record.ending == nil ? "legacy live, not supervised by next"
          : "legacy terminal, unproven by next") : "native record"),
    ])
  }

  private func escaped(_ value: String) -> String {
    String(decoding: (try? JSON.string(value).bytes()) ?? [], as: UTF8.self)
  }
}

public extension RecordMonitor where Time == ContinuousClock {
  init(source: any MonitorReading, output: any MonitorWriting) {
    self.init(source: source, output: output, clock: ContinuousClock())
  }
}
