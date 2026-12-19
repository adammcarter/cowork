import CoworkToolKit
import Foundation
internal import MCP

// @use-case:tools.sdk-session.a-launch-task-survives-a-restart#store
/// The SDK's task store, backed by the session's durable notes.
///
/// What this process made or changed is kept here. A task it never saw is
/// read from its note every time it is asked for, and kept once the note says
/// it ended, so a client that reconnects to a new process, or polls across a
/// daemon restart, still learns what became of it. Nothing here writes to the
/// note: the SDK cancels and fails tasks of its own accord (a caller that
/// left, a session that ended), and none of that may stop a worker or mark a
/// task cancelled. Only the `tasks/cancel` handler does.
///
/// Tasks never expire (TTL nil): a finished one lasts as long as its note.
actor DispatchTaskStore: TaskStore {
  static let pollInterval: Duration = .seconds(10)
  static let protocolVersion = "2026-07-28"

  private let notes: any TaskWatching
  private var kept: [String: TaskRecord] = [:]
  private var removed: Set<String> = []

  init(notes: any TaskWatching) {
    self.notes = notes
  }

  func insert(_ record: TaskRecord) {
    removed.remove(record.id)
    kept[record.id] = record
  }

  func record(id: String) async -> TaskRecord? {
    guard !removed.contains(id) else { return nil }
    if let record = kept[id] {
      return record
    }
    let read = await notes.watchedTask(id)
    guard let record = Self.record(id, read: read) else { return nil }
    // A note that says the task ended is kept; an unreachable one never is,
    // so the next poll asks again.
    if case .unreachable = read {
      return record
    }
    guard record.status.isTerminal, !removed.contains(id) else { return record }
    let settled = kept[id] ?? record
    kept[id] = settled
    return settled
  }

  func update(_ record: TaskRecord) {
    guard !removed.contains(record.id) else { return }
    kept[record.id] = record
  }

  func remove(id: String) {
    kept[id] = nil
    removed.insert(id)
  }

  func records(owner: String?) -> [TaskRecord] {
    kept.values.filter { $0.owner == owner }.sorted { $0.createdAt < $1.createdAt }
  }

  func removeExpired(asOf _: Date) -> [String] {
    []
  }

  /// The record a note reads as. Deterministic for a working task, so the
  /// SDK's compare-and-write sees the same record twice.
  static func record(_ id: String, read: WatchedTask) -> TaskRecord? {
    switch read {
    case .none:
      nil
    case let .working(since):
      made(id, since: since, status: .working)
    case let .cancelled(since):
      made(id, since: since, status: .cancelled, message: "The task was cancelled")
    case let .ended(answer, since):
      made(id, since: since, status: .completed, result: answer)
    case let .stopped(answer, since):
      made(id, since: since, status: .cancelled, message: TaskEnding.statusMessage(answer))
    case let .unreachable(answer):
      made(id, since: Date(), status: .completed, result: answer)
    }
  }

  private static func made(
    _ id: String,
    since: Date,
    status: TaskStatus,
    message: String? = nil,
    result answer: JSON? = nil,
  ) -> TaskRecord {
    TaskRecord(
      id: id,
      protocolVersion: protocolVersion,
      method: CallTool.name,
      createdAt: since,
      owner: nil,
      timeToLive: nil,
      pollInterval: pollInterval,
      status: status,
      statusMessage: message,
      lastUpdatedAt: since,
      result: answer.flatMap { try? Value(encoding: CallTool.Result(rendered: $0)) },
    )
  }
}

// @use-case:end tools.sdk-session.a-launch-task-survives-a-restart#store
