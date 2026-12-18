// @use-case:tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#reporter
/// Says what the session's diagnostics notice: each event as one line, and
/// each event about a watched dispatch on the status line of the task that
/// watches it.
///
/// Reports run one after another, in the order they were asked for, so two
/// tasks asking at once cannot read the same events twice; a caller's report
/// has finished when its call returns.
actor DiagnosticReporter {
  private let sampling: any DiagnosticSampling
  private let lines: any DiagnosticWriting
  private var watchers: [Int: Watcher] = [:]
  private var nextWatcher = 0
  private var last: Task<Void, Never>?

  init(sampling: any DiagnosticSampling, lines: any DiagnosticWriting) {
    self.sampling = sampling
    self.lines = lines
  }

  /// Puts each later event about `dispatch` on `status`, until `unwatch`.
  func watch(
    dispatch: String,
    status: @escaping @Sendable (String) async -> Void,
  ) -> Int {
    nextWatcher += 1
    watchers[nextWatcher] = Watcher(dispatch: dispatch, status: status)
    return nextWatcher
  }

  func unwatch(_ watcher: Int) {
    watchers[watcher] = nil
  }

  /// Reads the diagnostics once, after every report asked for before this one.
  func report() async {
    await inTurn {
      await self.say(self.sampling.sample())
    }
  }

  /// Says `events` the session knew without reading, in the same turn order.
  func announce(_ events: [any DiagnosticReporting]) async {
    await inTurn {
      await self.say(events)
    }
  }

  private func inTurn(_ work: @escaping @Sendable () async -> Void) async {
    let previous = last
    let next = Task {
      await previous?.value
      await work()
    }
    last = next
    await next.value
  }

  private func say(_ events: [any DiagnosticReporting]) async {
    for event in events {
      await lines.write(event.line)
      guard let dispatch = event.dispatch else { continue }
      for watcher in watchers.values where watcher.dispatch == dispatch {
        await watcher.status(event.statusLine)
      }
    }
  }
}

// @use-case:end tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line#reporter
