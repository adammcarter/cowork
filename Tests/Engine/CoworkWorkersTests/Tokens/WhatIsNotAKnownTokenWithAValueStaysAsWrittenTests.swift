//: @use-case:workers.tokens.what_is_not_a_known_token_with_a_value_stays_as_written
import Testing
import TestSupport
@testable import CoworkWorkers

/// Tokens are filled in values, once, left to right, and never in keys. The
/// task is never a substitution: it goes somewhere whole, or nowhere.
@Suite("workers.tokens.what_is_not_a_known_token_with_a_value_stays_as_written")
struct WhatIsNotAKnownTokenWithAValueStaysAsWrittenTests {
  let filler: any TokenFilling = Substitution()
  let values = TokenValues([.model: "opus", .effort: "high", .workspace: "/private/var/w"])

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
}

//: @use-case:end workers.tokens.what_is_not_a_known_token_with_a_value_stays_as_written
