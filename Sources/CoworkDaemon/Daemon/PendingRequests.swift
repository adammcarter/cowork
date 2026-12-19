import CoworkContract
import CoworkTransport
import Foundation

/// Only the requests on this connection; worker custody remains with Daemon.
actor PendingRequests {
  private var tasks: [UUID: Task<Void, Never>] = [:]
  private var closed = false

  func start(
    _ ask: SessionAsk,
    through registry: any RegistryAnswering,
    on connection: any SessionConnection,
  ) {
    guard !closed else { return }
    let ticket = UUID()
    tasks[ticket] = Task {
      if let answer = await RequestReply().read(ask, through: registry), !Task.isCancelled {
        try? await connection.reply(answer)
      }
      tasks[ticket] = nil
    }
  }

  func close() async {
    closed = true
    let joining = tasks
    for task in joining.values {
      task.cancel()
    }
    for task in joining.values {
      await task.value
    }
    tasks.removeAll()
  }
}
