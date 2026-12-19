import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.every-key-is-well-formed")
struct EveryKeyIsWellFormedTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.every-key-name-is-lower-snake-case-dots-allowed-between-words
  @Test func `every key name is lower snake case, dots allowed between words`() {
    for key in schema.allKeys {
      let allowed = lowerSnake.union(".".unicodeScalars)
      #expect(key.value.name.unicodeScalars.allSatisfy(allowed.contains), "\(key.path)")
      #expect(!key.value.name.hasPrefix("."), "\(key.path)")
      #expect(!key.value.name.hasSuffix("."), "\(key.path)")
    }
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.every-key-name-is-lower-snake-case-dots-allowed-between-words

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.no-table-declares-a-key-twice
  @Test func `no table declares a key twice`() {
    for table in schema.allTables {
      let names = table.value.keys.map(\.name)
      #expect(Set(names).count == names.count, "\(table.path)")
    }
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.no-table-declares-a-key-twice

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.no-table-declares-a-subtable-twice-or-one-that-shadows-a-key
  @Test func `no table declares a subtable twice, or one that shadows a key`() {
    for table in schema.allTables {
      let names = table.value.subtables.map(\.name)
      #expect(Set(names).count == names.count, "\(table.path)")
      #expect(Set(names).isDisjoint(with: table.value.keys.map(\.name)), "\(table.path)")
    }
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.no-table-declares-a-subtable-twice-or-one-that-shadows-a-key

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.no-key-arrived-after-the-version-that-declares-it
  @Test func `no key arrived after the version that declares it`() {
    for key in schema.allKeys {
      #expect((1 ... schema.version).contains(key.value.since), "\(key.path)")
    }
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.no-key-arrived-after-the-version-that-declares-it

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.every-key-says-what-it-means
  @Test func `every key says what it means`() {
    for key in schema.allKeys {
      #expect(!key.value.meaning.isEmpty, "\(key.path)")
    }
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.every-key-says-what-it-means

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.a-cli-row-must-say-how-it-starts-where-the-task-goes-how-it-is-read-and-judged
  @Test func `a cli row must say how it starts, where the task goes, how it is read and judged`() {
    for name in ["executable", "args", "task_delivery", "output", "verdict"] {
      #expect(schema.key(at: "cli.\(name)")?.requirement == .required, "\(name)")
    }
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.a-cli-row-must-say-how-it-starts-where-the-task-goes-how-it-is-read-and-judged

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.a-cli-row-has-models-isolate-and-session-beneath-it-and-env-as-a-table
  @Test func `a cli row has models, isolate and session beneath it, and env as a table`() {
    #expect(schema.table("cli")?.subtables.map(\.name) == ["models", "isolate", "session"])
    #expect(schema.key(at: "cli.env")?.type == .table(of: .string))
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.a-cli-row-has-models-isolate-and-session-beneath-it-and-env-as-a-table

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.a-tool-server-has-a-command-nothing-can-override-and-an-env-table
  @Test func `a tool server has a command nothing can override, and an env table`() {
    #expect(schema.key(at: "mcp.command")?.type == .path)
    #expect(schema.key(at: "mcp.command")?.requirement == .required)
    #expect(schema.key(at: "mcp.env")?.type == .table(of: .string))
  }

  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.a-tool-server-has-a-command-nothing-can-override-and-an-env-table

  // @use-case:config.schema.every-key-is-well-formed#unit-tests.a-credential-is-a-reference-never-a-value
  @Test func `a credential is a reference, never a value`() {
    #expect(schema.key(at: "provider.credential")?.type == .credentialReference)
    #expect(schema.key(at: "cli.credential")?.type == .credentialReference)
  }
  // @use-case:end config.schema.every-key-is-well-formed#unit-tests.a-credential-is-a-reference-never-a-value
}
