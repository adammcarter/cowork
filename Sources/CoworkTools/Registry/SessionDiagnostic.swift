import CoworkMCP
import CoworkRecords
import CoworkToolKit

/// No free-text payload can enter the diagnostic channel.
enum SessionDiagnostic: DiagnosticReporting {
  case configurationLoaded(backends: Int)
  case workerSpawned(DispatchID)
  case workerReaped(DispatchID, DispatchState)
  case boundExpired(DispatchID)
  case settlementFaulted(DispatchID)
  /// A role file cowork read and would not serve. The note is cowork's own
  /// closed vocabulary — a file name and a reason cowork chose — carried inside
  /// a framed value rather than as the event word, because the file name is
  /// text found on disk and never cowork speaking.
  case roleRefused(kind: String, note: String)

  /// The refusal a role warning states, its kind the warning's first word.
  static func refusing(_ warning: String) -> SessionDiagnostic {
    let kind = warning.split(separator: ":", maxSplits: 1).first.map(String.init) ?? warning
    return .roleRefused(kind: kind, note: warning)
  }

  var level: DiagnosticLevel {
    if case .boundExpired = self {
      return .warning
    }
    if case .settlementFaulted = self {
      return .error
    }
    if case .roleRefused = self {
      return .warning
    }
    return .info
  }

  var event: String {
    switch self {
    case .configurationLoaded: "configuration.loaded"
    case .workerSpawned: "worker.spawned"
    case .workerReaped: "worker.reaped"
    case .boundExpired: "bound.expired"
    case .settlementFaulted: "settlement.faulted"
    case .roleRefused: "role.refused"
    }
  }

  var dispatch: String? {
    switch self {
    case let .workerSpawned(id), let .workerReaped(id, _), let .boundExpired(id),
         let .settlementFaulted(id):
      id.value
    case .configurationLoaded, .roleRefused:
      nil
    }
  }

  /// The note last: it is the one field carrying text found on disk.
  var fields: [(name: String, value: String)] {
    switch self {
    case let .configurationLoaded(count):
      [("backends", String(count))]
    case let .workerReaped(_, state):
      [("state", state.rawValue)]
    case let .roleRefused(kind, note):
      [("kind", kind), ("note", note)]
    case .workerSpawned, .boundExpired, .settlementFaulted:
      []
    }
  }

  var data: JSON {
    switch self {
    case let .configurationLoaded(count):
      ["event": "configuration.loaded", "backends": .integer(Int64(count))]
    case let .workerSpawned(id):
      ["event": "worker.spawned", "dispatch": .string(id.value)]
    case let .workerReaped(id, state):
      ["event": "worker.reaped", "dispatch": .string(id.value), "state": .string(state.rawValue)]
    case let .boundExpired(id):
      ["event": "bound.expired", "dispatch": .string(id.value)]
    case let .settlementFaulted(id):
      ["event": "settlement.faulted", "dispatch": .string(id.value)]
    case let .roleRefused(kind, note):
      ["event": "role.refused", "kind": .string(kind), "note": .string(note)]
    }
  }
}
