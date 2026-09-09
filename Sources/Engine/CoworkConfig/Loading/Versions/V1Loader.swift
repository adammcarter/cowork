/// Loads a version 1 document. Shape first, through the schema; then the rules
/// only a loader can see; then the values.
public struct V1Loader: ConfigurationLoading {
  let schema: any SchemaDescribing = SchemaV1()

  public init() {}

  public func load(_ document: [String: ConfigValue]) -> LoadOutcome {
    guard let version = document["schema"]?.integer else {
      return .refused([.missingSchemaVersion])
    }
    guard version == schema.version else { return .refused([.unsupportedSchemaVersion(version)]) }
    let shape = schema.refusals(in: document)
    guard shape.isEmpty else { return .refused(shape) }

    var refusals: [Refusal] = []
    let clis = rows(in: document, "cli").mapValues { Self.cli(from: $0) }
    for (id, entries) in rows(in: document, "cli").sorted(by: { $0.key < $1.key }) {
      refusals += Self.cliRefusals(entries, at: "cli.\(id)")
      if clis[id]?.modelArgs != nil, rows(in: document, "provider")[id] != nil {
        refusals.append(.conflicts(at: "cli.\(id).model_args", with: "provider.\(id)"))
      }
    }
    for (id, entries) in rows(in: document, "provider").sorted(by: { $0.key < $1.key }) {
      refusals += Self.credentialRefusals(entries, at: "provider.\(id)")
    }
    let servers = rows(in: document, "mcp").mapValues { Self.server(from: $0) }
    for (id, entries) in rows(in: document, "mcp").sorted(by: { $0.key < $1.key }) {
      refusals += Self.environmentRefusals(entries["env"]?.table ?? [:], at: "mcp.\(id).env")
    }
    let retention = document["retention"]?.table ?? [:]
    refusals += Self.boundRefusals(
      retention.keys.sorted().map { ("retention.\($0)", retention[$0]?.integer) },
      minimum: 0,
    )
    guard refusals.isEmpty else { return .refused(refusals) }

    let general = document["general"]?.table ?? [:]
    return .loaded(Configuration(
      schemaVersion: document["schema"]?.integer ?? 1,
      general: General(attachment: general["workers"]?.table?["attachment"]?.string
        .flatMap(Attachment.init(rawValue:)) ?? .detached),
      providers: rows(in: document, "provider").mapValues { Self.provider(from: $0) },
      clis: clis,
      servers: servers,
      profiles: rows(in: document, "profile").mapValues { Self.profile(from: $0) },
      retention: Self.retention(from: document["retention"]?.table ?? [:]),
      roleProjects: document["roles"]?.table?["projects"]?.strings ?? [],
    ))
  }

  private func rows(
    in document: [String: ConfigValue],
    _ table: String,
  ) -> [String: [String: ConfigValue]] {
    (document[table]?.table ?? [:]).compactMapValues(\.table)
  }

  // MARK: The rules only a loader can see

  static func cliRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    var found: [Refusal] = []
    if row["task_delivery"]?.string == "argv", !(row["args"]?.strings ?? []).contains("{task}") {
      found.append(.taskNotAWholeArgument(at: "\(path).args"))
    }
    if let destination = row["credential_destination"]?.string {
      if !EnvironmentVariableName.isValid(destination) {
        found.append(.invalidEnvironmentVariable(at: "\(path).credential_destination"))
      } else if ProtectedVariables.isProtected(destination) {
        found.append(.protectedVariable(at: "\(path).credential_destination"))
      }
      if row["credential"] == nil, (row["providers"]?.strings ?? []).isEmpty {
        found.append(.requires(
          at: "\(path).credential_destination",
          other: "credential or providers",
        ))
      }
    }
    if let session = row["session"]?.table, session["driver"] == nil,
       session["protocol"] == nil
    {
      found.append(.missingKey(at: "\(path).session.driver"))
    }
    if row["session"]?.table?["driver"]?.string == "cowork-session-v1" {
      found.append(.unsupported(at: "\(path).session.driver.cowork-session-v1"))
    }
    found += credentialRefusals(row, at: path)
    found += tokenRefusals(row, at: path)
    found += companionRefusals(row, at: path)
    if let template = row["standing_file"]?.string, StandingFileTemplate(template) == nil {
      found.append(.notAStandingFileTemplate(at: "\(path).standing_file"))
    }
    found += boundRefusals(row, at: path)
    found += environmentRefusals(row["env"]?.table ?? [:], at: "\(path).env")
    return found
  }

  /// Lists that must carry their token somewhere.
  private static func tokenRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    let carried = [
      ("model_args", "{model}"), ("effort_args", "{effort}"), ("workspace_args", "{workspace}"),
      ("resume_args", "{resume}"), ("standing_args", "{standing_file}"), (
        "mcp_args",
        "{mcp_config}",
      ),
    ]
    return carried.compactMap { key, token in
      guard let list = row[key]?.strings, !list.contains(where: { $0.contains(token) }) else {
        return nil
      }
      return .tokenMissing(at: "\(path).\(key)", token: token)
    }
  }

  /// Keys that need another beside them, or cannot sit beside another.
  private static func companionRefusals(
    _ row: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    var found: [Refusal] = []
    let needs = [
      ("resume_args", "continuation_field"), ("standing_args", "standing_file"),
      ("mcp_file", "mcp_file_format"),
    ]
    for (key, other) in needs where row[key] != nil && row[other] == nil {
      found.append(.requires(at: "\(path).\(key)", other: other))
    }
    if row["mcp_file"] != nil, row["mcp_args"] != nil {
      found.append(.conflicts(at: "\(path).mcp_file", with: "mcp_args"))
    }
    return found
  }

  /// Durations must be positive; retention byte ceilings may also be zero.
  private static func boundRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    let session = [
      "turn_seconds",
      "input_wait_seconds",
      "total_seconds",
    ].map { ("\(path).session.\($0)", row["session"]?.table?[$0]?.integer) }
    return boundRefusals(
      [("\(path).timeout_seconds", row["timeout_seconds"]?.integer)] + session,
      minimum: 1,
    )
  }

  private static func boundRefusals(
    _ bounds: [(String, Int?)], minimum: Int,
  ) -> [Refusal] {
    bounds.compactMap { path, value in
      guard let value, value < minimum else { return nil }
      return minimum == 0
        ? .negativeBound(at: path, found: value)
        : .notPositive(at: path, found: value)
    }
  }

  private static func credentialRefusals(
    _ row: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    guard let text = row["credential"]?.string,
          let reference = CredentialReference(reference: text),
          ProtectedVariables.isProtected(reference.variable)
    else { return [] }
    return [.protectedCredential(at: "\(path).credential", variable: reference.variable)]
  }

  static func environmentRefusals(
    _ environment: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    environment.keys.sorted().compactMap { name in
      guard EnvironmentVariableName.isValid(name) else {
        return .invalidEnvironmentVariable(at: "\(path).\(name)")
      }
      if ProtectedVariables.isProtected(name) {
        return .protectedVariable(at: "\(path).\(name)")
      }
      if let value = environment[name]?.string, SecretLiteral.matches(name: name, value: value) {
        return .literalSecret(at: "\(path).\(name)")
      }
      return nil
    }
  }

  // MARK: Values, from a document the rules above have passed

  static func provider(from row: [String: ConfigValue]) -> Provider {
    Provider(
      kind: ProviderKind(rawValue: row["kind"]?.string ?? "") ?? .openAICompatible,
      baseURL: row["base_url"]?.string ?? "",
      chatPath: row["chat_path"]?.string,
      modelsPath: row["models_path"]?.string,
      credential: row["credential"]?.string.flatMap(CredentialReference.init(reference:)),
    )
  }

  static func cli(from row: [String: ConfigValue]) -> CLI {
    var cli = CLI(
      executable: row["executable"]?.string ?? "",
      args: row["args"]?.strings ?? [],
      taskDelivery: TaskDelivery(rawValue: row["task_delivery"]?.string ?? "") ?? .argv,
      output: OutputMode(rawValue: row["output"]?.string ?? "") ?? .raw,
      verdict: VerdictRule(rawValue: row["verdict"]?.string ?? "") ?? .exitCode,
    )
    cli.modelArgs = row["model_args"]?.strings
    cli.effortArgs = row["effort_args"]?.strings
    cli.workspaceArgs = row["workspace_args"]?.strings
    cli.resumeArgs = row["resume_args"]?.strings
    cli.credentialEnvironment = row["credential_destination"]?.string
    cli.credential = row["credential"]?.string.flatMap(CredentialReference.init(reference:))
    cli.providers = row["providers"]?.strings ?? []
    cli.timeoutSeconds = row["timeout_seconds"]?.integer
    cli.attachment = row["workers"]?.string.flatMap(Attachment.init(rawValue:))
    cli.standingFile = row["standing_file"]?.string
    cli.standingArgs = row["standing_args"]?.strings
    cli.continuationField = row["continuation_field"]?.string
    cli.mcpArgs = row["mcp_args"]?.strings
    cli.mcpServerArgs = row["mcp_server_args"]?.strings
    cli.mcpEnvArgs = row["mcp_env_args"]?.strings
    cli.mcpFile = row["mcp_file"]?.string
    cli.mcpFileFormat = row["mcp_file_format"]?.string.flatMap(ToolServerFileFormat.init(rawValue:))
    cli.environment = row["env"]?.stringTable ?? [:]
    if let models = row["models"]?.table {
      cli.models = ModelListing(
        source: ModelListSource(rawValue: models["source"]?.string ?? "") ?? .commandOutput,
        args: models["args"]?.strings ?? [],
      )
    }
    if let isolate = row["isolate"]?.table {
      cli.isolation = Isolation(
        variable: isolate["var"]?.string ?? "", seed: isolate["seed"]?.string ?? "",
      )
    }
    if let session = row["session"]?.table {
      cli.session = Session(
        protocolName: SessionProtocol(rawValue: session["protocol"]?.string ?? "") ?? .streamJSON,
        args: session["args"]?.strings ?? [],
        resumeArgs: session["resume_args"]?.strings,
        driver: session["driver"]?.string,
        turnSeconds: session["turn_seconds"]?.integer,
        inputWaitSeconds: session["input_wait_seconds"]?.integer,
        totalSeconds: session["total_seconds"]?.integer,
      )
    }
    return cli
  }

  static func server(from row: [String: ConfigValue]) -> ToolServer {
    ToolServer(
      command: row["command"]?.string ?? "",
      args: row["args"]?.strings ?? [],
      environment: row["env"]?.stringTable ?? [:],
    )
  }

  static func profile(from row: [String: ConfigValue]) -> Profile {
    Profile(
      clis: row["cli"]?.strings ?? [],
      providers: row["providers"]?.strings ?? [],
      models: row["models"]?.strings ?? [],
      cliModels: (row["cli_models"]?.table ?? [:]).compactMapValues(\.strings),
    )
  }

  static func retention(from table: [String: ConfigValue]) -> Retention {
    Retention(
      ttlSeconds: table["ttl_seconds"]?.integer,
      liveBytesPerSource: table["live_bytes_per_source"]?.integer,
      liveBytesTotal: table["live_bytes_total"]?.integer,
      liveMirrorBytesPerSource: table["live_mirror_bytes_per_source"]?.integer,
      liveMirrorBytesTotal: table["live_mirror_bytes_total"]?.integer,
      sealedBytesTotal: table["sealed_bytes_total"]?.integer,
    )
  }
}

extension ConfigValue {
  /// The strings of an array of strings; nil for anything else.
  var strings: [String]? {
    guard let items = array else { return nil }
    let values = items.compactMap(\.string)
    return values.count == items.count ? values : nil
  }

  /// The entries of a table of strings; nil for anything else.
  var stringTable: [String: String]? {
    guard let entries = table else { return nil }
    let values = entries.compactMapValues(\.string)
    return values.count == entries.count ? values : nil
  }
}
