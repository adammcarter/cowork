import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.closed-sets-and-defaults-are-coherent")
struct ClosedSetsAndDefaultsAreCoherentTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  // @use-case:config.schema.closed-sets-and-defaults-are-coherent#unit-tests.every-enumerated-value-is-lower-snake-case-and-there-are-at-least-two
  @Test func `every enumerated value is lower snake case, and there are at least two`() {
    for key in schema.allKeys {
      guard case let .oneOf(values) = key.value.type else { continue }
      #expect(values.count >= 2, "\(key.path)")
      for value in values {
        #expect(value.unicodeScalars.allSatisfy(lowerSnake.contains), "\(key.path) = \(value)")
      }
    }
  }

  // @use-case:end config.schema.closed-sets-and-defaults-are-coherent#unit-tests.every-enumerated-value-is-lower-snake-case-and-there-are-at-least-two

  // @use-case:config.schema.closed-sets-and-defaults-are-coherent#unit-tests.a-default-is-one-of-the-key-s-own-values-and-a-required-key-has-none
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

  // @use-case:end config.schema.closed-sets-and-defaults-are-coherent#unit-tests.a-default-is-one-of-the-key-s-own-values-and-a-required-key-has-none

  // @use-case:config.schema.closed-sets-and-defaults-are-coherent#unit-tests.the-closed-sets-are-the-ones-the-old-tree-shipped
  @Test func `the closed sets are the ones the old tree shipped`() {
    #expect(
      schema.key(at: "cli.task_delivery")?.type
        == .oneOf(["argv", "stdin_raw", "stdin_json_stream_user"]),
    )
    #expect(schema.key(at: "cli.output")?.type == .oneOf([
      "raw",
      "json_field",
      "stream_json_result",
      "stream_json_steps",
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
  // @use-case:end config.schema.closed-sets-and-defaults-are-coherent#unit-tests.the-closed-sets-are-the-ones-the-old-tree-shipped
}
