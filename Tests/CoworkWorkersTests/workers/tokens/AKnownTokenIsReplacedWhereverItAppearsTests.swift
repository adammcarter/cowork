import Testing
import TestSupport
@testable import CoworkWorkers

/// Tokens are filled in values, once, left to right, and never in keys. The
/// task is never a substitution: it goes somewhere whole, or nowhere.
@Suite("workers.tokens.a-known-token-is-replaced-wherever-it-appears")
struct AKnownTokenIsReplacedWhereverItAppearsTests {
  let filler: any TokenFilling = Substitution()
  let values = TokenValues([.model: "opus", .effort: "high", .workspace: "/private/var/w"])

  // @use-case:workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.a-known-token-is-replaced-wherever-it-appears
  @Test(arguments: [
    ("--model={model}", "--model=opus"),
    ("{model}", "opus"),
    ("{model}{effort}", "opushigh"),
    ("{workspace}/.standing.md", "/private/var/w/.standing.md"),
    ("plain", "plain"),
    ("", ""),
    ("{model} and {model}", "opus and opus"),
  ])
  func `a known token is replaced wherever it appears`(text: String, expected: String) {
    #expect(filler.fill(text, with: values) == expected)
  }

  // @use-case:end workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.a-known-token-is-replaced-wherever-it-appears

  // @use-case:workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.a-list-is-filled-element-by-element-and-keeps-its-shape
  @Test func `a list is filled element by element and keeps its shape`() {
    #expect(filler.fill(["-m", "{model}", "--effort={effort}", "{task}"], with: values)
      == ["-m", "opus", "--effort=high", "{task}"])
    #expect(filler.fill([], with: values).isEmpty)
  }

  // @use-case:end workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.a-list-is-filled-element-by-element-and-keeps-its-shape

  // @use-case:workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.a-table-s-values-are-filled-and-its-keys-are-never-touched
  @Test func `a table's values are filled and its keys are never touched`() {
    let table = ["OYSTER_AGENT": "{model}", "{model}": "{effort}", "PLAIN": "x"]
    #expect(filler.fill(table, with: values) == [
      "OYSTER_AGENT": "opus",
      "{model}": "high",
      "PLAIN": "x",
    ])
  }

  // @use-case:end workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.a-table-s-values-are-filled-and-its-keys-are-never-touched

  // @use-case:workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.every-token-is-found-in-a-text-once-each-in-order
  @Test func `every token is found in a text, once each, in order`() {
    #expect(Token.found(in: "{effort} {model} {effort} {task} {nope}") == [.effort, .model, .task])
    #expect(Token.found(in: "none here").isEmpty)
    #expect(Token.found(in: "{unclosed").isEmpty)
  }

  // @use-case:end workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.every-token-is-found-in-a-text-once-each-in-order

  // @use-case:workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.the-closed-set-spells-every-token-in-braces-and-lower-snake-case
  @Test func `the closed set spells every token in braces and lower snake case`() {
    for token in Token.allCases {
      let raw = token.rawValue
      #expect(raw.hasPrefix("{") && raw.hasSuffix("}"), "\(raw)")
      let inner = raw.dropFirst().dropLast()
      #expect(inner.allSatisfy { $0.isLowercase || $0 == "_" }, "\(raw)")
    }
  }
  // @use-case:end workers.tokens.a-known-token-is-replaced-wherever-it-appears#unit-tests.the-closed-set-spells-every-token-in-braces-and-lower-snake-case
}
