import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Synchronization

/// One scripted process. Says its stdout, then its stderr, lingers, then ends;
/// stopped early, it ends by signal at once.
public final class MockHandle: ProcessHandle, Sendable {
  private struct State {
    var stopped = false
    var ended = false
    var lingering: Task<Void, Never>?
  }

  public let pid: Int32
  public let events: AsyncStream<ProcessEvent>
  private let continuation: AsyncStream<ProcessEvent>.Continuation
  private let state = Mutex(State())
  private let containment: Containment
  private let surveys = Mutex(0)
  /// "stopped" when asked to stop, "ended" when its ending is said.
  private let counts = Tally()

  /// How many times this handle was asked for a containment verdict. A run owes
  /// exactly one survey per ending; a second would scan a world that has moved.
  public var surveyCount: Int {
    surveys.withLock { $0 }
  }

  public func contained(for _: DispatchID) async -> Containment {
    surveys.withLock { $0 += 1 }
    return containment
  }

  init(
    pid: Int32,
    script: MockSpawner.Script,
    clock: any Clock<Duration>,
  ) {
    self.pid = pid
    containment = script.containment
    let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
    self.events = events
    self.continuation = continuation
    if !script.stdout.isEmpty {
      continuation.yield(.output(.stdout, script.stdout))
    }
    if !script.stderr.isEmpty {
      continuation.yield(.output(.stderr, script.stderr))
    }
    // The linger runs on the caller's clock, not the wall. A scripted process
    // that "runs for sixty seconds" is how a test reaches a timeout or a late
    // exit, and sleeping for real made the test wait for it — which is why
    // several of them sat on a real sleep long enough to be sure. Given a
    // ManualClock the same script resolves the moment the dial is turned.
    // Held strongly: a process ends whether or not anyone still holds its
    // handle, and a caller that kept only the events must still see the end.
    let lingering = Task {
      if script.lingers > .zero {
        try? await clock.sleep(for: script.lingers)
      }
      self.end(with: script.ending)
    }
    state.withLock { $0.lingering = lingering }
  }

  public var stopped: Bool {
    state.withLock { $0.stopped }
  }

  /// Returns once this process has been asked to stop, or on cancellation.
  public func whenStopped() async {
    await counts.reach("stopped", 1)
  }

  /// Returns once this process has said its ending, or on cancellation.
  public func whenEnded() async {
    await counts.reach("ended", 1)
  }

  public func stop(gracePeriod _: Duration) async {
    let lingering = state.withLock { state -> Task<Void, Never>? in
      state.stopped = true
      return state.lingering
    }
    counts.add("stopped")
    lingering?.cancel()
    end(with: .signalled(SIGTERM))
  }

  private func end(with ending: ProcessEvent) {
    let first: Bool = state.withLock { state in
      guard !state.ended else { return false }
      state.ended = true
      return true
    }
    guard first else { return }
    continuation.yield(ending)
    continuation.finish()
    counts.add("ended")
  }
}
