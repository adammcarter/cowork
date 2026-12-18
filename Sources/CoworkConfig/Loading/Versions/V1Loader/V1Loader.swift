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
    for key in ["live_mirror_bytes_per_source", "live_mirror_bytes_total"]
      where (retention[key]?.integer ?? -1) >= 0
    {
      refusals.append(.unsupported(at: "retention.\(key)"))
    }
    refusals += Self.boundRefusals(
      retention.keys.sorted().map { ("retention.\($0)", retention[$0]?.integer) },
      minimum: 0,
    )
    let general = document["general"]?.table ?? [:]
    let sessionLabels = Self.sessionLabels(in: general, refusing: &refusals)
    guard refusals.isEmpty else { return .refused(refusals) }

    return .loaded(Configuration(
      schemaVersion: document["schema"]?.integer ?? 1,
      general: General(
        attachment: general["workers"]?.table?["attachment"]?.string
          .flatMap(Attachment.init(rawValue:)) ?? .detached,
        sessionLabels: sessionLabels,
      ),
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
}
