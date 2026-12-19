import CoworkConfig

/// Finds the schema a file's first line names.
public protocol SchemaResolving: Sendable {
  func schema(for version: Int) -> (any SchemaDescribing)?
}

public extension SchemaResolving {
  /// The document judged against the schema it names. A file with no readable
  /// version, or a version nobody knows, is refused for that alone: judging it
  /// against some other version would name faults it may not have.
  func refusals(in document: [String: ConfigValue]) -> [Refusal] {
    guard let version = document["schema"]?.integer else { return [.missingSchemaVersion] }
    guard let schema = schema(for: version) else { return [.unsupportedSchemaVersion(version)] }
    return schema.refusals(in: document)
  }
}
