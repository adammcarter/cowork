import CoworkBackends
import CoworkConfig
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers
import Foundation

extension Daemon {
  func sessionConfiguration(
    _ source: any ConfigurationDescribing,
    hello: SessionHello,
    on connection: any SessionConnection,
  ) async -> (any ConfigurationDescribing)? {
    do { return try ProjectConfiguration.read(root: hello.workingDirectory, configuration: source)
    } catch {
      await connection.say(.refused(message: "cowork: project.invalid_selection", status: 78))
      await connection.close()
      return nil
    }
  }

  func answerToolAsk(
    _ ask: SessionAsk,
    from hello: SessionHello,
    source: any ConfigurationDescribing,
    launcher: any Launching,
    on connection: any SessionConnection,
  ) async {
    guard let request = RegistryInput.request(ask) else { return }
    let result: RegistryResult = if RegistryInput.valid(ask) {
      await toolResult(ask, hello: hello, source: source, launcher: launcher)
    } else {
      await say(DaemonRefusal.requestMalformed("invalid request"))
    }
    try? await connection.reply(SessionAnswer(request: request, result: result))
  }

  private func toolResult(
    _ ask: SessionAsk,
    hello: SessionHello,
    source: any ConfigurationDescribing,
    launcher: any Launching,
  ) async -> RegistryResult {
    switch ask {
    case let .startCorrelated(_, request, row):
      if let refusal = await start(request, as: row, from: hello, through: launcher) {
        return await say(refusal)
      }
      return .started(request.id)
    case .cancelCorrelated, .stopTask: return await cancelResult(ask, hello: hello)
    case let .output(_, id, stream, offset, limit, from):
      return await outputResult(
        id: id,
        stream: stream,
        offset: offset,
        limit: limit,
        from: from ?? .start,
      )
    case let .backends(_, backend):
      return await backendResult(source, backend: backend, hello: hello)
    case let .backendModels(_, backend):
      do { return try await .backendCatalogues(backendService(for: hello).models(
        source,
        backend: backend,
      )) } catch {
        return await say(error as? BackendFailure ?? .noAnswer)
      }
    case let .backendProve(_, backend):
      do {
        return try await .backendProof(backendService(for: hello).prove(source, backend: backend))
      } catch {
        return await say(error as? BackendFailure ?? .noAnswer)
      }
    default: return await say(DaemonRefusal.requestMalformed("not a tool ask"))
    }
  }

  /// A cancel by dispatch id asks whether this session owns the work; a stop
  /// by task id does not, since holding the task id is enough.
  private func cancelResult(_ ask: SessionAsk, hello: SessionHello) async -> RegistryResult {
    switch ask {
    case let .cancelCorrelated(_, id): await cancelTool(id, hello: hello)
    case let .stopTask(_, task): await stopTask(task)
    default: await say(DaemonRefusal.requestMalformed("not a cancel"))
    }
  }

  private func cancelTool(_ id: DispatchID, hello: SessionHello) async -> RegistryResult {
    if let ended = await endedRecord(id) {
      return ended
    }
    guard let held = await attachments.holding(id), held.session == hello.origin.session else {
      return await say(DaemonRefusal.cancelNotOwned, about: id)
    }
    return await stopHeld(id)
  }

  /// A dispatch that already ended and settled answers its record, and nothing
  /// is stopped.
  func endedRecord(_ id: DispatchID) async -> RegistryResult? {
    do {
      if let record = try await records.read(id), record.completion != nil, record.ending != nil {
        return .status(record)
      }
      return nil
    } catch { return await say(LedgerFailure.storage(error), about: id) }
  }

  /// Stops a worker this daemon holds, whoever asked, and answers its record.
  func stopHeld(_ id: DispatchID) async -> RegistryResult {
    await attachments.launchComplete(id)
    guard let ready = await attachments.holding(id) else { return await cancelledRecord(id) }
    await ready.handle?.cancel()
    if let handle = ready.handle {
      await finish(handle)
    } else {
      await finished(id)
    }
    return await cancelledRecord(id)
  }

  private func cancelledRecord(_ id: DispatchID) async -> RegistryResult {
    do {
      guard let record = try await records.read(id) else {
        return await say(LedgerFailure.notFound(id))
      }
      return .status(record)
    } catch { return await say(LedgerFailure.storage(error), about: id) }
  }

  private func outputResult(
    id: DispatchID,
    stream: OutputSource,
    offset: Int?,
    limit: Int,
    from: OutputAnchor,
  ) async -> RegistryResult {
    let record: Record
    do {
      guard let found = try await records.read(id) else {
        return await say(LedgerFailure.notFound(id))
      }
      record = found
    } catch { return await say(LedgerFailure.storage(error), about: id) }
    do {
      let retained = try await output.readSource(stream, of: id)
      let accounting = OutputAccounting(retained, terminal: record.ending != nil)
      let dispatchEnding = record.ending.map { $0.reason ?? $0.state.rawValue }
      // A generation that was swept answers in its own word, at any offset: an
      // empty page here would say the worker had been silent, and following a
      // continuation would read whatever now sits at that offset.
      guard !retained.purged else {
        return .output(Self.purged(
          retained,
          accounting: accounting,
          offset: offset,
          endCause: dispatchEnding,
        ))
      }
      // @use-case:tools.output.the-end-of-an-output-reads-in-one-call#end-page-start
      // An end page starts limit bytes before the last kept byte, and never
      // before the first one.
      let start = from == .end
        ? retained.droppedBytes + max(0, retained.bytes.count - limit)
        : offset ?? retained.droppedBytes
      // @use-case:end tools.output.the-end-of-an-output-reads-in-one-call#end-page-start
      guard start >= retained.droppedBytes
      else { return await say(DaemonRefusal.cursorInvalid("output was trimmed"), about: id) }
      let relative = start - retained.droppedBytes
      guard relative <= retained.bytes.count
      else { return await say(DaemonRefusal.cursorInvalid("offset exceeds stream"), about: id) }
      let count = min(limit, retained.bytes.count - relative)
      let bytes = retained.bytes.subdata(in: relative ..< relative + count)
      let end = start + count
      return .output(OutputPage(
        bytes: bytes,
        offset: start,
        nextOffset: relative + count < retained.bytes.count || !retained
          .sealed ? end : nil,
        droppedBytes: retained.droppedBytes,
        sealed: retained.sealed,
        redactions: retained.redactions,
        generation: retained.generation,
        flushed: retained.flushed,
        endCause: dispatchEnding,
        availability: accounting.availability.rawValue,
        channelEnding: accounting.ending?.rawValue,
        purgeReason: accounting.purgeReason,
        completeSuffix: accounting.isCompleteSuffix && relative + count == retained.bytes.count,
      ))
    } catch { return await say(error, about: id) }
  }

  /// EVERY BACKEND THE SNAPSHOT LISTS, WITHOUT RUNNING ANY OF THEM.
  ///
  /// A listing starts no process and writes no record: it reads the snapshot,
  /// looks at the filesystem, and sends one bounded GET to each probeable
  /// endpoint. Nothing else leaves the daemon, and nothing here decides
  /// anything — the reader already did that, and a probe that overturned it
  /// would be a second opinion held by something that knows less.
  /// A generation that was swept answers in its own word, at any offset: an
  /// empty page here would say the worker had been silent, and following a
  /// continuation would read whatever now sits at that offset.
  private static func purged(
    _ retained: CapturedOutput,
    accounting: OutputAccounting,
    offset: Int?,
    endCause: String?,
  ) -> OutputPage {
    OutputPage(
      bytes: Data(),
      offset: offset ?? 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: retained.sealed,
      redactions: retained.redactions,
      generation: retained.generation,
      flushed: retained.flushed,
      endCause: endCause,
      availability: accounting.availability.rawValue,
      channelEnding: accounting.ending?.rawValue,
      purgeReason: accounting.purgeReason,
      completeSuffix: false,
    )
  }

  private func backendResult(
    _ source: any ConfigurationDescribing, backend: String?, hello: SessionHello,
  ) async -> RegistryResult {
    var selected: String?
    if let backend {
      do {
        selected = try RouteResolver().discoveryRow(backend, in: source)
      } catch {
        // The resolver's own word, so a name nothing configures reads
        // backend.unknown here exactly as it does for models and proof.
        return await say(error as? RouteFailure ?? DaemonRefusal.backendUnavailable)
      }
    }
    let endpoints = source.providers.keys.filter { source.lists($0) }.sorted()
      .filter { selected == nil || selected == $0 }
    let observed = endpoints.isEmpty
      ? [:]
      : await backendService(for: hello).reachability(source, endpoints: endpoints)
    let clis = source.clis.keys.filter { source.lists($0) }.sorted()
      .compactMap { id -> BackendDescription? in
        guard selected == nil || selected == id, let row = source.clis[id] else { return nil }
        return cliDescription(row, id: id, in: source)
      }
    let providers = endpoints.compactMap { id -> BackendDescription? in
      guard let row = source.providers[id] else { return nil }
      return BackendDescription(
        id: id,
        kind: "provider",
        model: "required",
        effort: false,
        toolServers: false,
        modelListing: row.modelsPath != nil,
        snapshotRevision: SnapshotRevision.of(id, in: source),
        // There is no process image to look at, so there is nothing a look could
        // buy. The endpoint's own evidence is its reachability observation.
        launchPreflight: "not_applicable",
        launchPreflightReason: "no_process_image",
        endpoint: row.baseURL,
        observation: observed[id],
        declaredServers: source.servers.keys.sorted(),
        warnings: [],
      )
    }
    let standing = await lastGood.stillOnDisk()
    return .backends(BackendsListing(
      rows: clis + providers,
      snapshotOnDisk: standing.state.rawValue,
      configurationReason: standing.reason,
    ))
  }

  private func cliDescription(
    _ row: any CLIDescribing, id: String, in source: any ConfigurationDescribing,
  ) -> BackendDescription {
    let look = backendAvailability(row)
    return BackendDescription(
      id: id,
      kind: "cli",
      model: row.allowedModels != nil ? "required" : row
        .modelArgs == nil ? "not_declared" : "optional",
      effort: row.effortArgs != nil,
      toolServers: row.supportsToolServers,
      modelListing: row.models != nil || row.allowedModels != nil,
      snapshotRevision: SnapshotRevision.of(id, in: source),
      // The CEILING A LOOK CAN BUY. A pathname that names an executable file is
      // evidence about a name, never about the bytes a dispatch would run.
      launchPreflight: look.available ? "candidate_by_metadata" : "unavailable",
      launchPreflightReason: look.evidence,
      // A look is not a handshake, however good the filesystem evidence is.
      interactive: row.session == nil ? "not_declared" : "configured_unverified",
      session: row.session == nil ? "not_declared" : "configured_unverified",
      standing: StandingWiring.wired(row),
      standingReason: StandingWiring.reason(row),
      declaredServers: source.servers.keys.sorted(),
      warnings: sessionWarnings(row),
      approval: row.approval.rawValue,
    )
  }
}
