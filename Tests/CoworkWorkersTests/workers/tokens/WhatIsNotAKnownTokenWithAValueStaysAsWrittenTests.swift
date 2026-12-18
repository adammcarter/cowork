import Testing
import TestSupport
@testable import CoworkWorkers

/// Tokens are filled in values, once, left to right, and never in keys. The
/// task is never a substitution: it goes somewhere whole, or nowhere.
@Suite("workers.tokens.what-is-not-a-known-token-with-a-value-stays-as-written")
struct WhatIsNotAKnownTokenWithAValueStaysAsWrittenTests {
  let filler: any TokenFilling = Substitution()
  let values = TokenValues([.model: "opus", .effort: "high", .workspace: "/private/var/w"])

  // @use-case:workers.tokens.what-is-not-a-known-token-with-a-value-stays-as-written#unit-tests.a-token-with-no-value-or-text-that-is-not-a-token-is-left-as-written
  @Test(arguments: [
    "{resume}",
    "{mcp_config}",
    "{standing_file}",
    "{unknown}",
    "{",
    "}",
    "{}",
    "{ model }",
    "{MODEL}",
  ])
  func `a token with no value, or text that is not a token, is left as written`(text: String) {
    #expect(filler.fill(text, with: values) == text)
  }
  // @use-case:end workers.tokens.what-is-not-a-known-token-with-a-value-stays-as-written#unit-tests.a-token-with-no-value-or-text-that-is-not-a-token-is-left-as-written
}
