import CoworkContract
import CoworkMCP
import CoworkToolKit

/// No free-text payload can enter the diagnostic channel.
enum SessionDiagnostic: DiagnosticReporting {
  case configurationLoaded(backends: Int)
  case workerSpawned(DispatchID)
  case workerReaped(DispatchID, DispatchState)
  case boundExpired(DispatchID)
  case settlementFaulted(DispatchID)
  /// The configuration file has changed since the session attached, and the
  /// new one loads: it applies when the session reconnects.
  case configurationChanged

  var level: DiagnosticLevel {
    if case .boundExpired = self {
      return .warning
    }
    if case .settlementFaulted = self {
      return .error
    }
    if case .configurationChanged = self {
      return .notice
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
    case .configurationChanged: "configuration.changed_since_attach"
    }
  }

  var dispatch: String? {
    switch self {
    case let .workerSpawned(id), let .workerReaped(id, _), let .boundExpired(id),
         let .settlementFaulted(id):
      id.value
    case .configurationLoaded, .configurationChanged:
      nil
    }
  }

  var fields: [(name: String, value: String)] {
    switch self {
    case let .configurationLoaded(count):
      [("backends", String(count))]
    case let .workerReaped(_, state):
      [("state", state.rawValue)]
    case .configurationChanged:
      [("applies-on", "reconnect")]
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
    case .configurationChanged:
      ["event": "configuration.changed_since_attach", "applies-on": "reconnect"]
    }
  }
}
