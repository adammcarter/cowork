import Foundation

/// Holds the feeding task until it has left the pipe, including cancellation,
/// and counts what the child left unread once cowork lets go of stdin.
actor StdinDelivery {
  private let writer: StdinWriter
  private let backlog: any InputBacklogMeasuring
  private var feeding: Task<Void, Never>?
  private var closing: Task<Void, Never>?
  /// What was still unread when cowork closed its write side; nil until then,
  /// or when it could not be counted.
  private var leftUnread: Int?

  init(
    writer: StdinWriter,
    backlog: any InputBacklogMeasuring,
  ) {
    self.writer = writer
    self.backlog = backlog
  }

  /// Feeds `pipe`'s write side and counts what its read side still holds.
  /// Made before the spawn, while cowork still holds both.
  init(feeding pipe: Pipe) throws {
    try self.init(
      writer: StdinWriter(pipe.fileHandleForWriting),
      backlog: PipeBacklog(pipe.fileHandleForReading),
    )
  }

  func start(_ data: Data?, keepOpen: Bool = false) {
    guard feeding == nil, closing == nil else { return }
    feeding = Task { await writer.feed(data, keepOpen: keepOpen) }
  }

  func send(_ frame: ConversationFrame) async throws(InputFailure) {
    try await write(frame.bytes())
  }

  func write(_ bytes: Data) async throws(InputFailure) {
    await feeding?.value
    guard closing == nil else { throw .closed }
    try await writer.write(bytes)
  }

  // @use-case:workers.process.what-the-child-left-unread-is-counted-at-the-pipe#judged-from-what-is-left
  /// Whether the child read the whole launch task, from what it left unread.
  /// Asked after the ending, by which time the drains have closed stdin and
  /// the count is the one taken then; asked earlier, it counts now. Only when
  /// nothing can be counted does it fall back to whether the task reached the
  /// pipe at all.
  func taskWasTaken() async -> Bool {
    await feeding?.value
    let unread: Int?
    if let closing {
      await closing.value
      unread = leftUnread
    } else {
      unread = await backlog.unreadBytes()
    }
    guard let unread else { return await writer.taskWasHandedOver }
    return await writer.taskWasTaken(unread: unread)
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-at-the-pipe#judged-from-what-is-left

  func close() async {
    if let closing {
      await closing.value
      return
    }
    let closing = Task {
      feeding?.cancel()
      await writer.close()
      await feeding?.value
      await writer.release()
      leftUnread = await backlog.release()
    }
    self.closing = closing
    await closing.value
  }
}
