import CoworkConfig
import CoworkWorkers
import Foundation

public func backendServices(
  programs: (any BackendProgramRunning)? = nil,
  http: any CatalogueHTTP = catalogueHTTP(),
  probes: any EndpointProbing = endpointProbe(),
  files: any ProofFiles = proofFiles(),
  credentials: any Credentials,
  clock: any Clock<Duration> = ContinuousClock(),
  bounds: BackendBounds = BackendBounds(),
  homes: any ThrowawayHomeProviding = throwawayHomes(),
) -> any BackendServing {
  BackendServices(
    programs: programs ?? backendProgramRunner(clock: clock),
    homes: homes,
    http: http,
    probes: probes,
    files: files,
    secrets: BackendSecrets(credentials: credentials),
    clock: clock,
    bounds: bounds,
  )
}

struct BackendServices: BackendServing {
  let programs: any BackendProgramRunning
  let homes: any ThrowawayHomeProviding
  let http: any CatalogueHTTP
  let probes: any EndpointProbing
  let files: any ProofFiles
  let secrets: BackendSecrets
  let clock: any Clock<Duration>
  let bounds: BackendBounds

  func models(
    _ configuration: any ConfigurationDescribing,
    backend: String?,
  ) async throws -> [BackendCatalogue] {
    let names: [String]
    if let backend {
      guard let name = try? RouteResolver().discoveryRow(backend, in: configuration) else {
        throw BackendFailure.unknownBackend
      }
      guard configuration.clis[name] != nil || configuration.providers[name] != nil
      else { throw BackendFailure.unknownBackend }
      guard configuration.clis[name]?.models != nil || configuration.clis[name]?
        .allowedModels != nil
        || configuration.providers[name]?
        .modelsPath != nil
      else { throw BackendFailure.modelsUnavailable }
      names = [name]
    } else {
      names = Set(configuration.clis.keys).union(configuration.providers.keys)
        .filter { configuration.lists($0) }.sorted()
    }
    return try await BackendDeadline.run(clock: clock, within: .seconds(30)) {
      var rows: [BackendCatalogue] = []
      var bytes = 0
      for name in names {
        try Task.checkCancellation()
        let row = await catalogue(configuration, name: name).selected(by: configuration)
        bytes += try JSONEncoder().encode(row).count
        guard bytes <= 1024 * 1024 else { throw BackendFailure.responseTooLarge }
        rows.append(row)
      }
      return rows
    }
  }

  private func catalogue(
    _ configuration: any ConfigurationDescribing,
    name: String,
  ) async -> BackendCatalogue {
    do {
      if let row = configuration.clis[name] {
        return try await cliCatalogue(row, name: name)
      }
      guard let row = configuration.providers[name] else { throw BackendFailure.unknownBackend }
      return try await providerCatalogue(row, name: name)
    } catch let fault as BackendFailure { return BackendCatalogue(backend: name, fault: fault)
    } catch is CancellationError { return BackendCatalogue(
      backend: name,
      fault: .cancelled,
    ) } catch { return BackendCatalogue(backend: name, fault: .noAnswer) }
  }

  // @use-case:backends.allowed-models.catalogues-offer-only-admitted-models#catalogue
  private func cliCatalogue(
    _ row: any CLIDescribing,
    name: String,
  ) async throws -> BackendCatalogue {
    guard let recipe = row.models else {
      guard let allowed = row.allowedModels else { throw BackendFailure.modelsUnavailable }
      return BackendCatalogue(backend: name, models: allowed.map { CatalogueModel(id: $0) })
    }
    let secret = try secrets.resolve(row.credential)
    // Use the existing environment policy, without front-provider dispatch requirements.
    let environment: WorkerEnvironment
    do {
      environment = try EnvironmentBuilder(credentials: EnvironmentCredentials(
        row.credential.flatMap { reference in secret.map { [reference.variable: $0] } } ?? [:],
      )).build(
        for: row,
        providers: [:],
        fronting: nil,
        values: TokenValues(),
      )
    } catch { throw BackendFailure.credentialSource }
    let redaction = BackendRedaction(secrets: [secret].compactMap(\.self))
    let rpc = recipe.source == .stdioJSONRPCModelList
    let result = try await isolated(row.isolation) { variables in
      try await programs.run(
        ProcessSpec(
          executable: (row.executable as NSString).expandingTildeInPath,
          arguments: recipe.args,
          environment: environment.variables
            .merging(Self.base(of: row)) { _, base in base }
            .merging(variables) { _, isolated in isolated },
        ),
        mode: rpc ? .rpc : .printed,
        within: bounds.catalogueTime,
        bytes: bounds.outputBytes,
      )
    }
    guard result.output.count <= bounds.outputBytes else { throw BackendFailure.responseTooLarge }
    if rpc {
      return try CatalogueParsing.structured(
        redaction.bytes(result.output),
        backend: name,
        rpc: true,
        redaction: redaction,
      )
    }
    guard result.ending == "exit:0" else { throw BackendFailure.commandFailed }
    guard let text = String(data: redaction.bytes(result.output), encoding: .utf8)
    else { throw BackendFailure.malformedBody }
    var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
    if lines.last?.isEmpty == true {
      lines.removeLast()
    }
    return BackendCatalogue(backend: name, transcript: lines)
  }

  // @use-case:end backends.allowed-models.catalogues-offer-only-admitted-models#catalogue

  // @use-case:backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#listing
  /// Runs `body` in the row's isolated homes, as a dispatch on it would run.
  private func isolated<Value: Sendable>(
    _ isolation: (any IsolationDescribing)?,
    _ body: ([String: String]) async throws -> Value,
  ) async throws -> Value {
    guard let isolation else { return try await body([:]) }
    return try await homes.withHomes(for: isolation, body)
  }

  /// The row's configuration content with no server list: what a worker on the
  /// row is handed, less its servers, so the listing sees the providers and
  /// models the row declares.
  private static func base(of row: any CLIDescribing) -> [String: String] {
    guard let variable = row.mcpVariable, let base = row.mcpVariableBase else { return [:] }
    return [variable: base]
  }

  // @use-case:end backends.catalogue.a-listing-runs-in-the-rows-own-isolated-homes#listing

  private func providerCatalogue(
    _ row: any ProviderDescribing,
    name: String,
  ) async throws -> BackendCatalogue {
    guard let path = row.modelsPath else { throw BackendFailure.modelsUnavailable }
    let base = row.baseURL.hasSuffix("/") ? String(row.baseURL.dropLast()) : row.baseURL
    let leaf = path.hasPrefix("/") ? String(path.dropFirst()) : path
    guard let url = URL(string: base + "/" + leaf), [
      "https",
      "http",
    ].contains(url.scheme),
      url.host != nil, url.user == nil, url.password == nil, url.fragment == nil
    else { throw BackendFailure.invalidEndpoint }
    let secret = try secrets.resolve(row.credential)
    var request = URLRequest(
      url: url,
      cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
      timeoutInterval: 10,
    )
    request.httpMethod = "GET"
    if let secret {
      request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
    }
    let built = request
    let reply = try await BackendDeadline.run(clock: clock, within: bounds.httpTime) {
      try await http.get(built, bytes: bounds.outputBytes)
    }
    guard reply.body.count <= bounds.outputBytes else { throw BackendFailure.responseTooLarge }
    guard (200 ..< 300).contains(reply.status) else { throw BackendFailure.httpError }
    let redaction = BackendRedaction(secrets: [secret].compactMap(\.self))
    return try CatalogueParsing.structured(
      redaction.bytes(reply.body),
      backend: name,
      rpc: false,
      redaction: redaction,
    )
  }
}
