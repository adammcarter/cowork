import Testing
@testable import CoworkConfig

/// Version 1 held to account. The hygiene tests run over every key there is, so
/// a key added carelessly is caught before any file is ever read against it; the
/// spot checks pin the contract the old tree shipped.
@Suite("config.schema.the-never-built-keys-are-absent")
struct TheNeverBuiltKeysAreAbsentTests {
  let schema = SchemaV1()
  let lowerSnake = Set("abcdefghijklmnopqrstuvwxyz_".unicodeScalars)

  // @use-case:config.schema.the-never-built-keys-are-absent#unit-tests.the-keys-the-old-tree-never-built-are-not-in-version-one
  @Test func `the keys the old tree never built are not in version one`() {
    for name in [
      "declare_args", "prepend_exe_dir_to_path", "output_field", "stop_reason_field",
      "idle_seconds", "credential_env",
    ] {
      #expect(schema.key(at: "cli.\(name)") == nil, "\(name)")
    }
  }
  // @use-case:end config.schema.the-never-built-keys-are-absent#unit-tests.the-keys-the-old-tree-never-built-are-not-in-version-one
}
