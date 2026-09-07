import CoworkRecords
import Foundation
import Synchronization

/// Streams drain before the ending, for at most 250 ms after the leader exits.
///
/// A `Mutex` rather than an actor because the calls into it are the pipes'
/// own readability handlers and the process's termination handler, which are
/// synchronous callbacks from Foundation and cannot suspend.
final class Drains: Sendable {
  private struct State {
    var open: Set<WorkerStream> = [.stdout, .stderr]
    var ending: ProcessEvent?
    var finished = false
    var waiters: [CheckedContinuation<Void, Never>] = []
  }

  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let state = Mutex(State())
  private let handles: [FileHandle]

  init(
    continuation: AsyncStream<ProcessEvent>.Continuation,
    stdout: FileHandle,
    stderr: FileHandle,
  ) {
    self.continuation = continuation
    handles = [stdout, stderr]
  }

  func read(_ handle: FileHandle, as stream: WorkerStream) {
    complete(state.withLock { state in
      guard !state.finished else { return nil }
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        state.open.remove(stream)
        return Self.settle(&state)
      }
      // Serialized with marking completion, so an in-flight callback cannot
      // publish bytes after the ending or use a handle the deadline has closed.
      continuation.yield(.output(stream, data))
      return nil
    })
  }

  func finish(with ending: ProcessEvent) {
    complete(state.withLock { state -> (ProcessEvent, [CheckedContinuation<Void, Never>])? in
      guard !state.finished else { return nil }
      state.ending = ending
      return Self.settle(&state)
    })
    Task {
      try? await Task.sleep(for: .milliseconds(250))
      self.expire()
    }
  }

  /// Returns once the ending has been sent; at once if it already was.
  func settled() async {
    await withCheckedContinuation { waiter in
      let already = state.withLock { state -> Bool in
        if state.finished {
          return true
        }
        state.waiters.append(waiter)
        return false
      }
      if already {
        waiter.resume()
      }
    }
  }

  private func expire() {
    complete(state.withLock { state -> (ProcessEvent, [CheckedContinuation<Void, Never>])? in
      state.open.removeAll()
      return Self.settle(&state)
    })
  }

  /// Both streams closed and the ending known, exactly once: what to send, and
  /// who was waiting for it. Decided under the lock, delivered outside it.
  private static func settle(_ state: inout State) -> (ProcessEvent, [CheckedContinuation<
    Void,
    Never,
  >])? {
    guard state.open.isEmpty, let ending = state.ending, !state.finished else { return nil }
    state.finished = true
    let waiters = state.waiters
    state.waiters = []
    return (ending, waiters)
  }

  private func complete(_ decided: (ProcessEvent, [CheckedContinuation<Void, Never>])?) {
    guard let (ending, waiters) = decided else { return }
    for handle in handles {
      handle.readabilityHandler = nil
      try? handle.close()
    }
    continuation.yield(ending)
    continuation.finish()
    for waiter in waiters {
      waiter.resume()
    }
  }
}
