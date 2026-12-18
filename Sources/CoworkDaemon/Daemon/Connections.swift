import CoworkTransport
import Foundation

/// Holds only live connection tasks, and closes and joins all of them at departure.
actor Connections {
  private var tasks: [UUID: Task<Void, Never>] = [:]
  private var connections: [UUID: ManagedConnection] = [:]
  private var stopped = false
  private var leavingReason: String?

  func start(
    _ connection: any SessionConnection,
    serving: @escaping @Sendable (any SessionConnection) async -> Void,
  ) async {
    guard !stopped else { await connection.close()
      return
    }
    let id = UUID()
    let managed = ManagedConnection(connection)
    connections[id] = managed
    if let leavingReason {
      await managed.leaving(because: leavingReason)
    }
    tasks[id] = Task {
      await serving(managed)
      self.finished(id)
    }
  }

  /// Tells every connection, and any that arrives after, that the daemon is
  /// leaving on purpose. Each says it only once it has served its session.
  func leaving(because reason: String) async {
    leavingReason = reason
    let telling = connections
    await withTaskGroup(of: Void.self) { group in
      for connection in telling.values {
        group.addTask { await connection.leaving(because: reason) }
      }
    }
  }

  func stop() async {
    stopped = true
    let joining = tasks
    let closing = connections
    for task in joining.values {
      task.cancel()
    }
    await withTaskGroup(of: Void.self) { group in
      for connection in closing.values {
        group.addTask { await connection.close() }
      }
    }
    for task in joining.values {
      await task.value
    }
  }

  private func finished(_ id: UUID) {
    tasks[id] = nil
    connections[id] = nil
  }
}
