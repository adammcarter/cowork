import CoworkConfig

/// Random schemas and documents that conform to them, from a seed.
///
/// The property tests build a schema nobody wrote, a document that satisfies it,
/// and then break the document in exactly one way. Whatever the shapes, the
/// validator must find that one fault and nothing else.
public struct SchemaGenerator {
  var random: SeededGenerator

  public init(seed: UInt64) {
    random = SeededGenerator(seed: seed)
  }

  // MARK: Schemas

  /// A schema with one to four top-level tables, at least one keyed so that
  /// `identifiers(in:)` has somewhere to point.
  public mutating func schema() -> GeneratedSchema {
    let count = Int.random(in: 1 ... 4, using: &random)
    var tables: [Table] = []
    let keyedName = "keyed0"
    for index in 0 ..< count {
      let keyed = index == 0 || Bool.random(using: &random)
      let name = keyed ? "keyed\(index)" : "single\(index)"
      let subtables = Bool.random(using: &random) ? [table(
        named: "sub",
        keyed: keyedName,
        depth: 1,
      )] : []
      tables.append(table(
        named: name,
        keyed: keyedName,
        kind: keyed ? .keyed : .single,
        subtables: subtables,
      ))
    }
    return GeneratedSchema(tables: tables)
  }

  private mutating func table(
    named name: String, keyed: String, kind: TableKind = .single, depth: Int = 0,
    subtables: [Table] = [],
  ) -> Table {
    let count = Int.random(in: 1 ... 6, using: &random)
    var keys: [Key] = []
    for index in 0 ..< count {
      let type = valueType(referencing: keyed)
      let required = Bool.random(using: &random)
      let dotted = depth == 0 && index == 0 && Bool.random(using: &random)
      let keyName = dotted ? "group.key\(index)" : "key\(index)"
      keys.append(Key(keyName, type, required ? .required : .optional(default: nil), meaning: "m"))
    }
    return Table(name, kind: kind, keys: keys, subtables: subtables)
  }

  private mutating func valueType(referencing keyed: String) -> ValueType {
    let choices: [ValueType] = [
      .string, .integer, .boolean, .path, .relativePath, .url, .stringList,
      .table(of: Bool.random(using: &random) ? .string : .stringList),
      .oneOf(["alpha", "beta", "gamma"]), .credentialReference, .identifiers(in: keyed),
    ]
    return choices[Int.random(in: 0 ..< choices.count, using: &random)]
  }

  // MARK: Documents

  /// A document every rule of `schema` accepts.
  public mutating func conformingDocument(for schema: GeneratedSchema) -> [String: ConfigValue] {
    var document: [String: ConfigValue] = ["schema": .integer(schema.version)]
    // Keyed tables first, so identifiers have ids to name.
    var ids: [String] = []
    for table in schema.tables where table.kind == .keyed {
      let count = Int.random(in: 1 ... 3, using: &random)
      var rows: [String: ConfigValue] = [:]
      for index in 0 ..< count {
        let id = "row\(index)"
        ids.append(id)
        rows[id] = .table(entries(for: table, ids: ["row0"]))
      }
      document[table.name] = .table(rows)
    }
    for table in schema.tables where table.kind == .single {
      document[table.name] = .table(entries(for: table, ids: ["row0"]))
    }
    return document
  }

  private mutating func entries(
    for table: any TableDescribing,
    ids: [String],
  ) -> [String: ConfigValue] {
    var entries: [String: ConfigValue] = [:]
    for key in table.keys where key.requirement == .required || Bool.random(using: &random) {
      let value = conformingValue(for: key.type, ids: ids)
      let segments = key.name.split(separator: ".").map(String.init)
      if segments.count == 2 {
        var nested = entries[segments[0]]?.table ?? [:]
        nested[segments[1]] = value
        entries[segments[0]] = .table(nested)
      } else {
        entries[key.name] = value
      }
    }
    for subtable in table.subtables where Bool.random(using: &random) {
      entries[subtable.name] = .table(self.entries(for: subtable, ids: ids))
    }
    return entries
  }

  public mutating func conformingValue(for type: ValueType, ids: [String]) -> ConfigValue {
    switch type {
    case .string, .path: .string(word())
    case .integer: .integer(Int.random(in: -1000 ... 1000, using: &random))
    case .boolean: .boolean(Bool.random(using: &random))
    case .relativePath: .string("\(word())/\(word())")
    case .url: .string("https://\(word()).example.com")
    case .stringList: .array((0 ..< Int.random(in: 0 ... 3, using: &random)).map { _ in
        .string(word())
      })
    case let .table(of: inner):
      .table(Dictionary(uniqueKeysWithValues: (0 ..< Int.random(in: 0 ... 3, using: &random))
          .map { ("k\($0)", conformingValue(for: inner, ids: ids)) }))
    case let .oneOf(values): .string(values[Int.random(in: 0 ..< values.count, using: &random)])
    case .credentialReference: .string("env:\(word().uppercased())_KEY")
    case .identifiers: .array(ids.map { .string($0) })
    }
  }

  /// A value that is wrong for `type` in exactly one way, with the refusal it
  /// should earn at `path`.
  public mutating func breakingValue(
    for type: ValueType,
    at path: String,
  ) -> (ConfigValue, Refusal) {
    switch type {
    case .string, .path:
      (.integer(1), .wrongType(at: path, wanted: type, found: "an integer"))
    case .integer:
      (.string("1"), .wrongType(at: path, wanted: type, found: "a string"))
    case .boolean:
      (.string("true"), .wrongType(at: path, wanted: type, found: "a string"))
    case .stringList:
      (
        .array([.integer(1)]),
        .wrongType(at: path, wanted: type, found: "an array holding an integer"),
      )
    case .table:
      (.string("x"), .wrongType(at: path, wanted: type, found: "a string"))
    case let .oneOf(values):
      (.string("delta"), .notOneOf(at: path, found: "delta", allowed: values))
    case .relativePath:
      (.string("/abs/x"), .notARelativePath(at: path, found: "/abs/x"))
    case .url:
      (.string("ftp://x"), .notAURL(at: path, found: "ftp://x"))
    case .credentialReference:
      (.string("sk-live"), .notACredentialReference(at: path, found: "sk-live"))
    case let .identifiers(in: table):
      (.array([.string("nobody")]), .unknownIdentifier(at: path, found: "nobody", in: table))
    }
  }

  private mutating func word() -> String {
    let letters = Array("abcdefghijklmnopqrstuvwxyz")
    return String((0 ..< Int.random(in: 1 ... 8, using: &random)).map { _ in
      letters[Int.random(in: 0 ..< letters.count, using: &random)]
    })
  }
}

public struct GeneratedSchema: SchemaDescribing {
  public let version = 1
  public let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
  public let tables: [any TableDescribing]

  public init(tables: [Table]) {
    self.tables = tables
  }
}
