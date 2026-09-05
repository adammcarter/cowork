/// Holding a document to a schema. Every fault is collected and named by its
/// dotted path; nothing is corrected on the writer's behalf.
public extension SchemaDescribing {
  /// Every refusal this document earns against this schema.
  func refusals(in document: [String: ConfigValue]) -> [Refusal] {
    // The version line first, because a file without one is judged against
    // nothing else.
    guard let version = document["schema"] else { return [.missingSchemaVersion] }
    var found: [Refusal] = []
    if version.integer == nil {
      found.append(.wrongType(at: "schema", wanted: .integer, found: version.described))
    }
    found += strayTopLevelRefusals(in: document)
    for table in tables {
      found += table.refusals(inDocument: document)
    }
    return found
  }

  /// Every top-level entry is `schema`, a known table, or refused by name.
  private func strayTopLevelRefusals(in document: [String: ConfigValue]) -> [Refusal] {
    let known = Set(tables.map(\.name)).union(topLevelKeys.map(\.name))
    return document.keys.sorted()
      .filter { !known.contains($0) }
      .map { document[$0]?.table == nil ? .unknownKey(at: $0) : .unknownTable($0) }
  }
}

extension TableDescribing {
  /// This table's refusals as it appears at the top of the document: once for a
  /// single table, once per row for a keyed one.
  func refusals(inDocument document: [String: ConfigValue]) -> [Refusal] {
    switch (kind, document[name]) {
    case (.single, nil):
      return refusals(in: [:], at: name, document: document)
    case let (.single, .some(value)):
      guard let entries = value.table else { return [Self.notATable(at: name, value)] }
      return refusals(in: entries, at: name, document: document)
    case (.keyed, nil):
      return []
    case let (.keyed, .some(value)):
      guard let rows = value.table else { return [Self.notATable(at: name, value)] }
      return rows.sorted(by: { $0.key < $1.key }).flatMap { id, row -> [Refusal] in
        let path = "\(name).\(id)"
        guard let entries = row.table else { return [Self.notATable(at: path, row)] }
        return refusals(in: entries, at: path, document: document)
      }
    }
  }

  /// The refusals one table's entries earn. `document` is the whole file, for
  /// keys that refer across tables.
  func refusals(
    in entries: [String: ConfigValue], at path: String, document: [String: ConfigValue],
  ) -> [Refusal] {
    var found: [Refusal] = []
    for key in keys {
      found += key.refusals(in: entries, at: path, document: document)
    }
    found += dottedKeyRefusals(in: entries, at: path)
    for subtable in subtables {
      guard let value = entries[subtable.name] else { continue }
      let subPath = "\(path).\(subtable.name)"
      guard let nested = value.table else {
        found.append(Self.notATable(at: subPath, value))
        continue
      }
      found += subtable.refusals(in: nested, at: subPath, document: document)
    }
    let claimed = Set(keys.map(\.firstSegment)).union(subtables.map(\.name))
    found += entries.keys.sorted().filter { !claimed.contains($0) }
      .map { .unknownKey(at: "\(path).\($0)") }
    return found
  }

  /// A dotted key claims its first segment as a nested table; anything else in
  /// that nested table is unknown by its full path.
  private func dottedKeyRefusals(in entries: [String: ConfigValue], at path: String) -> [Refusal] {
    let dotted = keys.filter { $0.name.contains(".") }
    let heads = Set(dotted.map(\.firstSegment))
    return heads.sorted().flatMap { head -> [Refusal] in
      guard let nested = entries[head]?.table else { return [] }
      let known = Set(dotted.filter { $0.firstSegment == head }.map(\.secondSegment))
      return nested.keys.sorted().filter { !known.contains($0) }
        .map { .unknownKey(at: "\(path).\(head).\($0)") }
    }
  }

  private static func notATable(at path: String, _ value: ConfigValue) -> Refusal {
    .wrongType(at: path, wanted: .table(of: .string), found: value.described)
  }
}

extension KeyDescribing {
  /// This key's refusals within one table's entries: absent when required, or
  /// present and wrong.
  func refusals(
    in entries: [String: ConfigValue], at path: String, document: [String: ConfigValue],
  ) -> [Refusal] {
    let keyPath = "\(path).\(name)"
    guard let value = ConfigValue.table(entries).value(at: segments) else {
      return requirement == .required ? [.missingKey(at: keyPath)] : []
    }
    return type.refusals(for: value, at: keyPath) { table in
      Set(document[table]?.table?.keys.map(\.self) ?? [])
    }
  }

  var segments: [String] {
    name.split(separator: ".").map(String.init)
  }

  var firstSegment: String {
    segments[0]
  }

  var secondSegment: String {
    segments.count > 1 ? segments[1] : ""
  }
}

extension ConfigValue {
  /// The value at a dotted key's segments, descending tables.
  func value(at segments: [String]) -> ConfigValue? {
    var current = self
    for segment in segments {
      guard let next = current.table?[segment] else { return nil }
      current = next
    }
    return current
  }
}
