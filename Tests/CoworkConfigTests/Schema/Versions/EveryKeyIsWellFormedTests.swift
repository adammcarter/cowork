//: @use-case:config.schema.every_key_is_well_formed
import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.every_key_is_well_formed")
struct EveryKeyIsWellFormedTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  @Test func `every key name is lower snake case, dots allowed between words`() {
    for key in schema.allKeys {
      let allowed = lowerSnake.union(".".unicodeScalars)
      #expect(key.value.name.unicodeScalars.allSatisfy(allowed.contains), "\(key.path)")
      #expect(!key.value.name.hasPrefix("."), "\(key.path)")
      #expect(!key.value.name.hasSuffix("."), "\(key.path)")
    }
  }

  @Test func `no table declares a key twice`() {
    for table in schema.allTables {
      let names = table.value.keys.map(\.name)
      #expect(Set(names).count == names.count, "\(table.path)")
    }
  }

  @Test func `no table declares a subtable twice, or one that shadows a key`() {
    for table in schema.allTables {
      let names = table.value.subtables.map(\.name)
      #expect(Set(names).count == names.count, "\(table.path)")
      #expect(Set(names).isDisjoint(with: table.value.keys.map(\.name)), "\(table.path)")
    }
  }

  @Test func `no key arrived after the version that declares it`() {
    for key in schema.allKeys {
      #expect((1 ... schema.version).contains(key.value.since), "\(key.path)")
    }
  }

  @Test func `every key says what it means`() {
    for key in schema.allKeys {
      #expect(!key.value.meaning.isEmpty, "\(key.path)")
    }
  }

  @Test func `a cli row must say how it starts, where the task goes, how it is read and judged`() {
    for name in ["executable", "args", "task_delivery", "output", "verdict"] {
      #expect(schema.key(at: "cli.\(name)")?.requirement == .required, "\(name)")
    }
  }

  @Test func `a cli row has models, isolate and session beneath it, and env as a table`() {
    #expect(schema.table("cli")?.subtables.map(\.name) == ["models", "isolate", "session"])
    #expect(schema.key(at: "cli.env")?.type == .table(of: .string))
  }

  @Test func `a tool server has a command nothing can override, and an env table`() {
    #expect(schema.key(at: "mcp.command")?.type == .path)
    #expect(schema.key(at: "mcp.command")?.requirement == .required)
    #expect(schema.key(at: "mcp.env")?.type == .table(of: .string))
  }

  @Test func `a credential is a reference, never a value`() {
    #expect(schema.key(at: "provider.credential")?.type == .credentialReference)
    #expect(schema.key(at: "cli.credential")?.type == .credentialReference)
  }
}

//: @use-case:end config.schema.every_key_is_well_formed
