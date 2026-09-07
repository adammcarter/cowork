/// `Serialising` as turns: whoever asks next waits for whoever is writing now.
///
/// An actor holds the queue of those waiting; the turn itself is held by the
/// TASK, across every suspension its write makes, and handed on only when the
/// write is whole. Nothing blocks and no thread is spent: a hundred writers
/// waiting their turn are a hundred parked continuations.
public actor WriteTurns: Serialising {
  private var busy = false
  private var queued: [CheckedContinuation<Void, Never>] = []

  public init() {}

  public func inOrder(_ work: @escaping @Sendable () async -> WireFault?) async -> WireFault? {
    await take()
    let said = await work()
    give()
    return said
  }

  private func take() async {
    guard busy else {
      busy = true
      return
    }
    await withCheckedContinuation { queued.append($0) }
  }

  /// Hands the turn straight to the next in line, so `busy` stays true and
  /// nobody arriving in between can jump the queue.
  private func give() {
    guard !queued.isEmpty else {
      busy = false
      return
    }
    queued.removeFirst().resume()
  }
}
