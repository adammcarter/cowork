/// What a schema of `~/.cowork/config.toml` says about itself.
///
/// Everything that needs to know what the file may contain depends on this and
/// never on a particular version: the parser validates against it and refuses by
/// name, `capabilities` lists it, the document is rendered from it. A version is
/// one adopter; a test's five-line schema is another.
public protocol SchemaDescribing: Sendable {
  /// The version this declaration describes. A file names the version it was
  /// written to on its first line and is read against that declaration only.
  var version: Int { get }
  /// Keys that sit above every table.
  var topLevelKeys: [any KeyDescribing] { get }
  /// The tables allowed at the top level, in the order the document lists them.
  var tables: [any TableDescribing] { get }
}

public extension SchemaDescribing {
  /// A top-level table by name.
  func table(_ name: String) -> (any TableDescribing)? {
    tables.first { $0.name == name }
  }

  /// A key by its dotted path: `cli.task_delivery`, `cli.session.turn_seconds`,
  /// `general.workers.attachment`. Keys may themselves contain dots, so at each
  /// table the whole remainder is tried as a key before descending.
  func key(at path: String) -> (any KeyDescribing)? {
    var parts = path.split(separator: ".").map(String.init)
    guard !parts.isEmpty else { return nil }
    var table = table(parts.removeFirst())
    while let current = table {
      if let key = current.key(parts.joined(separator: ".")) {
        return key
      }
      guard !parts.isEmpty, let next = current.subtable(parts[0]) else { return nil }
      parts.removeFirst()
      table = next
    }
    return nil
  }

  /// Every table, top level and nested, depth first, each with its path.
  var allTables: [Placed<any TableDescribing>] {
    tables.flatMap { $0.placed(under: "") }
  }

  /// Every key in every table, each with its path.
  var allKeys: [Placed<any KeyDescribing>] {
    topLevelKeys.map { Placed(path: $0.name, $0) }
      + allTables.flatMap { table in
        table.value.keys.map { Placed(path: "\(table.path).\($0.name)", $0) }
      }
  }
}
