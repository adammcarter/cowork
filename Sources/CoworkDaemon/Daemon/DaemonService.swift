import CoworkTransport

/// Owns the serving tasks and joins them before returning the daemon's departure.
struct DaemonService: Sendable {
  let attachments: Attachments
  let lease: ServingLease
  let signals: any SignalWatching
  let accepting: any Accepting
  let clock: any Clock<Duration>
  let watchingEvery: Duration
  let drain: @Sendable (String) async -> Departure
  let tick: @Sendable () async throws -> Void
  let attend: @Sendable (any SessionConnection) async -> Void
  let log: any DaemonLogWriting

  func run() async -> Departure {
    let (departures, saying) = AsyncStream<Departure>.makeStream()
    let stop = Stopping()
    let connections = Connections()
    let stopping = Task { await watchStops(stop, telling: connections, saying: saying) }
    let watching = Task { await watchRetirement(stopping, saying: saying) }
    let serving = Task { await accept(connections, saying: saying) }
    var departure = await departed(from: departures, stopping: stop)
    stopping.cancel()
    await stopping.value
    if let stopped = await stop.joined() {
      if case .refused = departure {} else {
        departure = stopped
      }
    }
    watching.cancel()
    serving.cancel()
    await serving.value
    await connections.stop()
    await watching.value
    return departure
  }

  private func departed(
    from departures: AsyncStream<Departure>, stopping stop: Stopping,
  ) async -> Departure {
    var departure = Departure.stopped
    for await first in departures {
      departure = first
      break
    }
    if Task.isCancelled {
      departure = await stop.run {
        await attachments.beginStop()
        return await drain("cowork run was cancelled")
      }
    }
    if case .refused = departure {
      let drained = await stop.run {
        await attachments.beginStop()
        return await drain("cowork could not continue serving")
      }
      if case .refused = drained {
        departure = drained
      }
    }
    return departure
  }

  private func watchStops(
    _ stop: Stopping,
    telling connections: Connections,
    saying: AsyncStream<Departure>.Continuation,
  ) async {
    for await _ in await signals.stops() {
      guard !Task.isCancelled else { break }
      let departure = await stop.run {
        await attachments.beginStop()
        // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#told-first
        // Said while every connection is still open, so a session hears that
        // the end coming is a stop before it sees the end.
        await connections.leaving(because: "cowork was stopped")
        // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#told-first
        // @use-case:daemon.departure.a-stop-is-written-in-the-daemons-own-log#written-once
        // Once per stop, never per connection: a session that arrives later is
        // told too, and the log would otherwise say the same stop again.
        await log.noteLeaving(because: "cowork was stopped")
        // @use-case:end daemon.departure.a-stop-is-written-in-the-daemons-own-log#written-once
        // Signal stops retain the early listener release contract. Task
        // cancellation keeps its serving lease until the drain and joins finish.
        await lease.surrender(accepting)
        return await drain("cowork was stopped")
      }
      saying.yield(departure)
      break
    }
  }

  private func watchRetirement(
    _ stopping: Task<Void, Never>, saying: AsyncStream<Departure>.Continuation,
  ) async {
    var failing = false
    while !Task.isCancelled {
      try? await clock.sleep(for: failing ? watchingEvery * 4 : watchingEvery)
      guard !Task.isCancelled else { break }
      if await attachments.stopping {
        await stopping.value
        break
      }
      // @use-case:daemon.inheritance.a-failed-look-at-the-records-is-tried-again#logged-once-and-retried
      // No error here is the loss of the lease: a tick only reads records and
      // claims single dispatches. Leaving over one would end every worker held.
      do {
        try await tick()
        failing = false
      } catch {
        if !failing {
          await log.noteRetrying(after: error)
        }
        failing = true
      }
      // @use-case:end daemon.inheritance.a-failed-look-at-the-records-is-tried-again#logged-once-and-retried
      guard await attachments.mayLeave else { continue }
      await saying.yield(.retired(attachments.retiring ?? "asked to"))
      break
    }
  }

  private func accept(
    _ connections: Connections, saying: AsyncStream<Departure>.Continuation,
  ) async {
    let arrivals = await accepting.arrivals()
    if let refusal = await accepting.refusal {
      saying.yield(.refused(refusal, status: 74))
      return
    }
    for await connection in arrivals {
      await connections.start(connection, serving: attend)
    }
    if let refusal = await accepting.refusal {
      saying.yield(.refused(refusal, status: 74))
    }
  }
}
