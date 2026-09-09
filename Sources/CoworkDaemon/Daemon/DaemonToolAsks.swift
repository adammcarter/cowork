import CoworkBackends
import CoworkConfig
import CoworkRecords
import CoworkTransport
import CoworkWorkers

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
      .malformed("invalid request")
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
      let reply = LaunchReplyConnection()
      guard await start(request, as: row, from: hello, through: launcher, on: reply) else {
        return await .unavailable(reply.refusal ?? "launchRefused")
      }
      return .started(request.id)
    case let .cancelCorrelated(_, id): return await cancelTool(id, hello: hello)
    case let .output(_, id, stream, offset, limit):
      return await outputResult(id: id, stream: stream, offset: offset, limit: limit)
    case let .backends(_, backend): return backendResult(source, backend: backend)
    case let .backendModels(_, backend):
      do { return try await .backendCatalogues(backendService(for: hello).models(
        source,
        backend: backend,
      )) } catch {
        return .unavailable((error as? BackendFailure ?? .noAnswer).rawValue)
      }
    case let .backendProve(_, backend):
      do {
        return try await .backendProof(backendService(for: hello).prove(source, backend: backend))
      } catch {
        return .unavailable((error as? BackendFailure ?? .noAnswer).rawValue)
      }
    default: return .malformed("not a tool ask")
    }
  }

  private func cancelTool(_ id: DispatchID, hello: SessionHello) async -> RegistryResult {
    do {
      if let record = try await records.read(id), record.completion != nil, record.ending != nil {
        return .status(record)
      }
    } catch { return .refused(.storage(error)) }
    guard let held = await attachments.holding(id), held.session == hello.origin.session else {
      return .unavailable("cancel.not_owned: no live dispatch owned by this session")
    }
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
      guard let record = try await records.read(id) else { return .refused(.notFound(id)) }
      return .status(record)
    } catch { return .refused(.storage(error)) }
  }

  private func outputResult(
    id: DispatchID, stream: OutputSource, offset: Int?, limit: Int,
  ) async -> RegistryResult {
    let record: Record
    do {
      guard let found = try await records.read(id) else { return .refused(.notFound(id)) }
      record = found
    } catch { return .refused(.storage(error)) }
    do {
      let retained = try await output.readSource(stream, of: id)
      let start = offset ?? retained.droppedBytes
      guard start >= retained.droppedBytes
      else { return .unavailable("cursorInvalid: output was trimmed") }
      let relative = start - retained.droppedBytes
      guard relative <= retained.bytes.count
      else { return .unavailable("cursorInvalid: offset exceeds stream") }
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
        endCause: record.ending.map { $0.reason ?? $0.state.rawValue },
      ))
    } catch { return .unavailable("output.read_failed: \(error)") }
  }

  private func backendResult(
    _ source: any ConfigurationDescribing, backend: String?,
  ) -> RegistryResult {
    let selected: String?
    if let backend {
      guard let row = try? RouteResolver().discoveryRow(backend, in: source)
      else { return .unavailable("backend.unavailable") }
      selected = row
    } else {
      selected = nil
    }
    let clis = source.clis.keys.filter { source.lists($0) }.sorted()
      .compactMap { id -> BackendDescription? in
        guard selected == nil || selected == id, let row = source.clis[id] else { return nil }
        return BackendDescription(
          id: id,
          kind: "cli",
          model: row.modelArgs == nil ? "not_declared" : "optional",
          effort: row.effortArgs != nil,
          toolServers: row.supportsToolServers,
          modelListing: row.models != nil,
          available: backendAvailability(row).available,
          availabilityEvidence: backendAvailability(row).evidence,
          declaredServers: source.servers.keys.sorted(),
          warnings: sessionWarnings(row),
        )
      }
    let providers = source.providers.keys.filter { source.lists($0) }.sorted()
      .compactMap { id -> BackendDescription? in
        guard selected == nil || selected == id else { return nil }
        return BackendDescription(
          id: id,
          kind: "provider",
          model: "required",
          effort: false,
          toolServers: false,
          modelListing: source.providers[id]?.modelsPath != nil,
          availabilityEvidence: "endpoint_not_probed",
          declaredServers: source.servers.keys.sorted(),
          warnings: [],
        )
      }
    return .backends(clis + providers)
  }
}
