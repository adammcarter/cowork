import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
struct SchemaV1Tests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  // MARK: Identity

  @Test func `version one is version one`() {
    #expect(schema.version == 1)
  }

  @Test func `the version key is the one top-level key, required, an integer`() {
    #expect(schema.topLevelKeys.map(\.name) == ["schema"])
    #expect(schema.topLevelKeys[0].type == .integer)
    #expect(schema.topLevelKeys[0].requirement == .required)
  }

  @Test func `the top-level tables are exactly these`() {
    #expect(
      schema.tables.map(\.name) == [
        "general", "provider", "cli", "mcp", "profile", "retention", "roles",
      ],
    )
  }

  @Test func `provider, cli and mcp are keyed by an id the user chooses`() {
    #expect(schema.table("provider")?.kind == .keyed)
    #expect(schema.table("cli")?.kind == .keyed)
    #expect(schema.table("mcp")?.kind == .keyed)
    #expect(schema.table("general")?.kind == .single)
    #expect(schema.table("retention")?.kind == .single)
  }

  // MARK: Hygiene, over every key there is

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

  @Test func `every enumerated value is lower snake case, and there are at least two`() {
    for key in schema.allKeys {
      guard case let .oneOf(values) = key.value.type else { continue }
      #expect(values.count >= 2, "\(key.path)")
      for value in values {
        #expect(value.unicodeScalars.allSatisfy(lowerSnake.contains), "\(key.path) = \(value)")
      }
    }
  }

  @Test func `a default is one of the key's own values, and a required key has none`() {
    for key in schema.allKeys {
      if case let .oneOf(values) = key.value.type, let fallback = key.value.defaultValue {
        #expect(values.contains(fallback), "\(key.path) defaults to a value it does not allow")
      }
      if key.value.requirement == .required {
        #expect(key.value.defaultValue == nil, "\(key.path) is required and has a default")
      }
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

  @Test func `a reference to another table names a keyed table that exists`() {
    for key in schema.allKeys {
      guard case let .identifiers(in: table) = key.value.type else { continue }
      #expect(schema.table(table)?.kind == .keyed, "\(key.path) refers to [\(table)]")
    }
  }

  // MARK: Spot checks on the contract itself

  @Test func `a cli row must say how it starts, where the task goes, how it is read and judged`() {
    for name in ["executable", "args", "task_delivery", "output", "verdict"] {
      #expect(schema.key(at: "cli.\(name)")?.requirement == .required, "\(name)")
    }
  }

  @Test func `the closed sets are the ones the old tree shipped`() {
    #expect(
      schema.key(at: "cli.task_delivery")?.type
        == .oneOf(["argv", "stdin_raw", "stdin_json_stream_user"]),
    )
    #expect(schema.key(at: "cli.output")?.type == .oneOf([
      "raw",
      "json_field",
      "stream_json_result",
    ]))
    #expect(
      schema.key(at: "cli.verdict")?.type == .oneOf([
        "exit_code",
        "declared_result",
        "stop_reason",
      ]),
    )
    #expect(
      schema.key(at: "cli.mcp_file_format")?.type == .oneOf([
        "mcp_servers_json",
        "mcp_servers_toml",
      ]),
    )
    #expect(schema.key(at: "provider.kind")?.type == .oneOf(["openai_compatible", "anthropic"]))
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

  @Test func `the keys the old tree never built are not in version one`() {
    for name in [
      "declare_args", "prepend_exe_dir_to_path", "output_field", "stop_reason_field",
      "idle_seconds", "credential_env",
    ] {
      #expect(schema.key(at: "cli.\(name)") == nil, "\(name)")
    }
  }
}
