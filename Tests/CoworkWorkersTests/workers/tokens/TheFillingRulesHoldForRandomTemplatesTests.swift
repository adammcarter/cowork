import Testing
import TestSupport
@testable import CoworkWorkers

/// The filler holds for text nobody wrote: random mixes of tokens, braces and
/// noise, from a seed.
@Suite("workers.tokens.the-filling-rules-hold-for-random-templates")
struct TheFillingRulesHoldForRandomTemplatesTests {
  let filler: any TokenFilling = Substitution()

  // @use-case:workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.after-filling-no-known-token-with-a-value-remains
  @Test(arguments: Seeds.property)
  func `after filling, no known token with a value remains`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let values = Self.values(&random)
    let text = Self.text(&random)
    let filled = filler.fill(text, with: values)
    for token in Token.found(in: filled) where values[token] != nil {
      Issue.record("seed \(seed): \(token.rawValue) survived in \(filled.debugDescription)")
    }
  }

  // @use-case:end workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.after-filling-no-known-token-with-a-value-remains

  // @use-case:workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.text-with-no-known-token-is-returned-unchanged
  @Test(arguments: Seeds.property)
  func `text with no known token is returned unchanged`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let values = Self.values(&random)
    let text = Self.text(&random)
    let stripped = Token.allCases
      .reduce(text) { $0.replacingOccurrences(of: $1.rawValue, with: "") }
    #expect(filler.fill(stripped, with: values) == stripped)
  }

  // @use-case:end workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.text-with-no-known-token-is-returned-unchanged

  // @use-case:workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.filling-is-idempotent-when-no-value-contains-a-token
  @Test(arguments: Seeds.property)
  func `filling is idempotent when no value contains a token`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let values = Self.values(&random)
    let once = filler.fill(Self.text(&random), with: values)
    #expect(filler.fill(once, with: values) == once)
  }

  // @use-case:end workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.filling-is-idempotent-when-no-value-contains-a-token

  // @use-case:workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.every-character-that-is-not-a-token-survives-in-order
  @Test(arguments: Seeds.property)
  func `every character that is not a token survives, in order`(seed: UInt64) {
    var random = SeededGenerator(seed: seed)
    let values = Self.values(&random)
    let text = Self.text(&random)
    let expected = Token.allCases.reduce(text) { $0.replacingOccurrences(
      of: $1.rawValue,
      with: values[$1] ?? $1.rawValue,
    ) }
    #expect(filler.fill(text, with: values) == expected)
  }

  // @use-case:end workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.every-character-that-is-not-a-token-survives-in-order

  // @use-case:workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.hostile-text-as-the-template-is-filled-or-left-never-crashed-on
  @Test(arguments: Hostile.strings)
  func `hostile text as the template is filled or left, never crashed on`(text: String) {
    _ = filler.fill(text, with: TokenValues([.model: "m"]))
    _ = Token.found(in: text)
  }

  // @use-case:end workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.hostile-text-as-the-template-is-filled-or-left-never-crashed-on

  // @use-case:workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.a-megabyte-of-template-fills-in-bounded-time
  @Test func `a megabyte of template fills in bounded time`() {
    let text = String(repeating: "arg {model} --effort={effort} {unknown} plain ", count: 20000)
    let (filled, cost) = ThreadWork.cost {
      filler.fill(text, with: TokenValues([.model: "opus", .effort: "high"]))
    }
    #expect(cost < .seconds(2), "filled in \(cost) of processor time")
    #expect(!filled.contains("{model}"))
    #expect(filled.contains("{unknown}"))
  }
  // @use-case:end workers.tokens.the-filling-rules-hold-for-random-templates#unit-tests.a-megabyte-of-template-fills-in-bounded-time
}

// MARK: - Helpers

private extension TheFillingRulesHoldForRandomTemplatesTests {
  static func values(_ random: inout SeededGenerator) -> TokenValues {
    var values = TokenValues()
    for token in Token.allCases where Bool.random(using: &random) {
      // No value holds a token here; that case has its own example test.
      values[token] = ["opus", "high", "/w", "x y", ""][Int.random(in: 0 ..< 5, using: &random)]
    }
    return values
  }

  /// Tokens, half-tokens, braces and words, shuffled.
  static func text(_ random: inout SeededGenerator) -> String {
    let pieces = Token.allCases.map(\.rawValue) + [
      "{",
      "}",
      "{}",
      "{nope}",
      "{ model }",
      "word",
      " ",
      "-x",
      "{MODEL}",
    ]
    return (0 ..< Int.random(in: 0 ... 30, using: &random))
      .map { _ in pieces[Int.random(in: 0 ..< pieces.count, using: &random)] }.joined()
  }
}
