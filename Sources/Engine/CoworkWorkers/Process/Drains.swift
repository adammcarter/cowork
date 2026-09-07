import CoworkRecords
import Foundation
import Synchronization

/// The two streams drain into one continuation, and the ending waits for both.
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

  init(continuation: AsyncStream<ProcessEvent>.Continuation) {
    self.continuation = continuation
  }

  func read(_ handle: FileHandle, as stream: WorkerStream) {
    let data = handle.availableData
    if data.isEmpty {
      handle.readabilityHandler = nil
      close(stream)
    } else {
      continuation.yield(.output(stream, data))
    }
  }

  func finish(with ending: ProcessEvent) {
    complete(state.withLock { state -> (ProcessEvent, [CheckedContinuation<Void, Never>])? in
      state.ending = ending
      return Self.settle(&state)
    })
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

  private func close(_ stream: WorkerStream) {
    complete(state.withLock { state -> (ProcessEvent, [CheckedContinuation<Void, Never>])? in
      state.open.remove(stream)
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
    continuation.yield(ending)
    continuation.finish()
    for waiter in waiters {
      waiter.resume()
    }
  }
}
