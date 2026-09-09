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
    let events = MonitorEvents(output: output, json: json, start: ContinuousClock().now)
    guard let ids = try await resolve(tokens, events: events) else { return 66 }
    let start = clock.now
    try await events.emit([
      "event": "notice",
      "message": "Watch to the ending; do not filter this stream.",
    ])
    var next = start
    var finished: Set<DispatchID> = []
    var failed = false
    var header = MonitorHeader(bound: bound)
    var observations = MonitorObservations()
    var mirror = MonitorMirror()
    var arrivals = MonitorArrivals()
    while true {
      try Task.checkCancellation()
      let records = try await source.records(session: session, ids: ids)
      for record in records where !finished.contains(record.id) {
        try await header.state(record, events: events)
        try await mirror.follow(record, source: source, events: events, enabled: mirroring)
        if try await observations.observe(record, events: events), bound != nil {
          return 76
        }
        if record.completion != nil || record.id.isLegacy, let ending = record.ending {
          if record.id.isLegacy {
            try await progress(record, include: include, events: events, arrivals: &arrivals)
          }
          try await state(record, ending: true, events: events)
          finished.insert(record.id)
          failed = failed || ending.state != .succeeded
        } else if clock.now >= next {
          try await progress(record, include: include, events: events, arrivals: &arrivals)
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

  private func resolve(
    _ tokens: [String],
    events: MonitorEvents,
  ) async throws -> [DispatchID]? {
    var ids: [DispatchID] = []
    for token in tokens {
      guard let id = try await source.resolve(token) else {
        // The token comes from a file anyone inside the records root can write,
        // so it is stated inside a framed value in both renderings and never as
        // a line of the monitor's own.
        try await events.emit([
          "event": "fault",
          "fault": "unresolvable-token",
          "token": .string(token),
          // Both causes, side by side: a root the caller got wrong and a
          // dispatch that has ended look identical from one of them alone.
          "records": .string(source.recordsRoot),
          "message": .string("no dispatch is indexed under this token in this records root — "
            + "it names nothing to watch"),
        ])
        return nil
      }
      ids.append(id)
    }
    return ids
  }

  private func progress(
    _ record: Record,
    include: String,
    events: MonitorEvents,
    arrivals: inout MonitorArrivals,
  ) async throws {
    let facts = include.split(separator: ",")
    if facts.contains("state") {
      try await state(record, ending: false, events: events)
    }
    if facts.contains("output") {
      try await arrivals.observe(record, source: source, events: events)
    }
  }

  private func state(_ record: Record, ending: Bool, events: MonitorEvents) async throws {
    var fields: [String: JSON] = [
      "event": .string(ending ? "ending" : "state"),
      "id": .string(record.id.value),
      "state": .string(record.state.rawValue),
      "completed": .bool(record.completion != nil),
      "evidence": .string(record.id.isLegacy
        ? (record.ending == nil ? "legacy live, not supervised by next"
          : "legacy terminal, unproven by next") : "native record"),
    ]
    if ending {
      // The one thing a reader wants next, named as a call this build SERVES.
      // Never `cowork <verb>`: the only subcommand of this binary a caller can
      // run is `monitor`, and a shell command for a tool that exists only over
      // MCP would send the caller to a program that is not there.
      fields["reads-output"] = "dispatch_output"
      fields["reads-output-call"] = .string(Self.call("dispatch_output", arguments: [
        "id": .string(record.id.value), "source": "stdout",
      ]))
    }
    try await events.emit(.object(fields))
  }

  /// One served MCP call, in the single-line JSON grammar the status contract
  /// mints — the same shape the awaiting-input directive already uses.
  private static func call(_ tool: String, arguments: JSON) -> String {
    let value: JSON = ["tool": .string(tool), "arguments": arguments]
    return String(decoding: (try? value.bytes()) ?? [], as: UTF8.self)
  }
}

public extension RecordMonitor where Time == ContinuousClock {
  init(source: any MonitorReading, output: any MonitorWriting) {
    self.init(source: source, output: output, clock: ContinuousClock())
  }
}
