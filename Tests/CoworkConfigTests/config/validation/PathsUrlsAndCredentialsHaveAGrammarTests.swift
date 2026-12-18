import Testing
@testable import CoworkConfig

/// A document is validated against a schema and every fault is named. Proven on
/// schemas written for each rule, five lines each, so a failure says which rule
/// broke and not which of sixty keys did.
@Suite("config.validation.paths-urls-and-credentials-have-a-grammar")
struct PathsUrlsAndCredentialsHaveAGrammarTests {
  let schema: any SchemaDescribing = Fixture()

  /// A document with everything a valid file needs and nothing else.
  let minimal: [String: ConfigValue] = [
    "schema": .integer(1),
    "single": .table(["needed": .string("x")]),
  ]

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-rejected-credential-is-retained-and-displayed-only-by-length
  @Test(arguments: ["sk-live-secret", "abcd", "🔑秘密"])
  func `a rejected credential is retained and displayed only by length`(secret: String) throws {
    let refusal = try #require(refusals(single(["secret": .string(secret)])).first)
    #expect(!refusal.message.contains(secret))
    #expect(!String(reflecting: refusal).contains(secret))
    #expect(refusal.message.contains("\(secret.count) characters"))
    #expect(refusal.path == "single.secret")
  }

  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-rejected-credential-is-retained-and-displayed-only-by-length

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-relative-path-is-exactly-one-directory-and-one-file
  @Test(arguments: ["/abs/file", "file", "a/b/c", "./x/y", "../x/y", "x/..", "x/", "/", ""])
  func `a relative path is exactly one directory and one file`(text: String) {
    #expect(refusals(single(["inside": .string(text)])) == [.notARelativePath(
      at: "single.inside",
      found: text,
    )])
  }

  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-relative-path-is-exactly-one-directory-and-one-file

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-relative-path-of-one-directory-and-one-file-is-accepted
  @Test func `a relative path of one directory and one file is accepted`() {
    #expect(refusals(single(["inside": .string(".grok/config.toml")])).isEmpty)
  }

  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-relative-path-of-one-directory-and-one-file-is-accepted

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-url-must-be-http-or-https-with-a-host
  @Test(arguments: ["ftp://x", "localhost:8080", "http://", "", "not a url"])
  func `a url must be http or https with a host`(text: String) {
    #expect(refusals(single(["origin": .string(text)])) == [.notAURL(
      at: "single.origin",
      found: text,
    )])
  }

  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-url-must-be-http-or-https-with-a-host

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.an-http-or-https-url-is-accepted
  @Test(arguments: ["http://127.0.0.1:8062", "https://api.example.com", "https://x/base"])
  func `an http or https url is accepted`(text: String) {
    #expect(refusals(single(["origin": .string(text)])).isEmpty)
  }

  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.an-http-or-https-url-is-accepted

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-credential-must-be-a-reference-to-an-upper-snake-case-variable
  @Test(arguments: ["sk-live-1234", "env:", "env:lower", "env:1ABC", "file:/x", "ENV:NAME", ""])
  func `a credential must be a reference to an upper snake case variable`(text: String) {
    #expect(
      refusals(single(["secret": .string(text)]))
        == [.notACredentialReference(at: "single.secret", length: text.count)],
    )
  }

  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-credential-must-be-a-reference-to-an-upper-snake-case-variable

  // @use-case:config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-credential-reference-to-a-variable-is-accepted
  @Test func `a credential reference to a variable is accepted`() {
    #expect(refusals(single(["secret": .string("env:NVIDIA_API_KEY")])).isEmpty)
  }
  // @use-case:end config.validation.paths-urls-and-credentials-have-a-grammar#unit-tests.a-credential-reference-to-a-variable-is-accepted
}

// MARK: - Helpers

private extension PathsUrlsAndCredentialsHaveAGrammarTests {
  /// A schema with one of each kind of thing, for the rules that need a target.
  struct Fixture: SchemaDescribing {
    let version = 1
    let topLevelKeys: [any KeyDescribing] = [Key("schema", .integer, .required, meaning: "v")]
    let tables: [any TableDescribing] = [
      Table("single", keys: [
        Key("needed", .string, .required, meaning: "m"),
        Key("number", .integer, meaning: "m"),
        Key("flag", .boolean, meaning: "m"),
        Key("spelling", .oneOf(["one", "two"]), .optional(default: "one"), meaning: "m"),
        Key("list", .stringList, meaning: "m"),
        Key("env", .table(of: .string), meaning: "m"),
        Key("lists", .table(of: .stringList), meaning: "m"),
        Key("where", .path, meaning: "m"),
        Key("inside", .relativePath, meaning: "m"),
        Key("origin", .url, meaning: "m"),
        Key("secret", .credentialReference, meaning: "m"),
        Key("rows", .identifiers(in: "family"), meaning: "m"),
        Key("dotted.name", .string, meaning: "m"),
      ]),
      Table(
        "family",
        kind: .keyed,
        keys: [Key("top", .string, .required, meaning: "m")],
        subtables: [Table("inner", keys: [Key("deep", .integer, meaning: "m")])],
      ),
    ]
  }

  private func refusals(_ document: [String: ConfigValue]) -> [Refusal] {
    schema.refusals(in: document)
  }

  private func single(_ extra: [String: ConfigValue]) -> [String: ConfigValue] {
    var document = minimal
    var table = extra
    if table["needed"] == nil {
      table["needed"] = .string("x")
    }
    document["single"] = .table(table)
    return document
  }
}
