import Foundation

/// Holds the feeding task until it has left the pipe, including cancellation,
/// and counts what the child left unread once cowork lets go of stdin.
actor StdinDelivery {
  private let writer: StdinWriter
  private let backlog: any InputBacklogMeasuring
  private var feeding: Task<Void, Never>?
  private var closing: Task<Void, Never>?
  /// The last count, taken once the run has ended; nil until then.
  private var releasing: Task<Int?, Never>?
  /// Set once the child was seen to have read its whole task, when the read
  /// side cowork held to count it was let go early.
  private var takenBeforeTheEnd = false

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
    await letGoOnceTaken()
    try await writer.write(bytes)
  }

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#judged-from-what-is-left
  /// Whether the child read the whole launch task, from what it left unread.
  /// Asked after the ending, by which time the drains have released stdin and
  /// the count is the one taken then; asked earlier, it counts now. Only when
  /// nothing can be counted does it fall back to whether the task reached the
  /// pipe at all.
  func taskWasTaken() async -> Bool {
    await feeding?.value
    if takenBeforeTheEnd {
      return true
    }
    let unread = if let releasing {
      await releasing.value
    } else {
      await backlog.unreadBytes()
    }
    guard let unread else { return await writer.taskWasHandedOver }
    return await writer.taskWasTaken(unread: unread)
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#judged-from-what-is-left

  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#let-go-once-taken
  /// Before each later write: once the child has read its whole task, the
  /// read side cowork held to count it is let go, so a child that has since
  /// closed its stdin breaks the pipe and the write fails at once, as it did
  /// before cowork held one. Until then a write lands behind the task, where
  /// a child that has not read it yet will find it.
  private func letGoOnceTaken() async {
    guard !takenBeforeTheEnd, releasing == nil else { return }
    guard let unread = await backlog.unreadBytes(),
          await writer.taskWasTaken(unread: unread)
    else { return }
    takenBeforeTheEnd = true
    _ = await backlog.release()
  }

  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#let-go-once-taken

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
    }
    self.closing = closing
    await closing.value
  }

  /// Once the run has ended: closes stdin if nothing has yet, takes the last
  /// count of what the child left unread, and lets go of the read side. A
  /// close before the end, as a conversation's finish makes, leaves the count
  /// open, because the child may still read what it was given.
  func release() async {
    if let releasing {
      _ = await releasing.value
      return
    }
    let releasing = Task {
      await close()
      return await backlog.release()
    }
    self.releasing = releasing
    _ = await releasing.value
  }
}
