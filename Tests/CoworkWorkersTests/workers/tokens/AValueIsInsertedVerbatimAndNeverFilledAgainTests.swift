import Testing
import TestSupport
@testable import CoworkWorkers

/// Tokens are filled in values, once, left to right, and never in keys. The
/// task is never a substitution: it goes somewhere whole, or nowhere.
@Suite("workers.tokens.a-value-is-inserted-verbatim-and-never-filled-again")
struct AValueIsInsertedVerbatimAndNeverFilledAgainTests {
  let filler: any TokenFilling = Substitution()
  let values = TokenValues([.model: "opus", .effort: "high", .workspace: "/private/var/w"])

  // @use-case:workers.tokens.a-value-is-inserted-verbatim-and-never-filled-again#unit-tests.a-value-is-inserted-verbatim-whatever-it-holds
  @Test(arguments: Hostile.strings)
  func `a value is inserted verbatim, whatever it holds`(value: String) {
    let values = TokenValues([.model: value])
    #expect(filler.fill("[{model}]", with: values) == "[\(value)]")
  }

  // @use-case:end workers.tokens.a-value-is-inserted-verbatim-and-never-filled-again#unit-tests.a-value-is-inserted-verbatim-whatever-it-holds

  // @use-case:workers.tokens.a-value-is-inserted-verbatim-and-never-filled-again#unit-tests.a-value-that-contains-a-token-is-inserted-not-filled-again
  @Test func `a value that contains a token is inserted, not filled again`() {
    let values = TokenValues([.model: "{effort}", .effort: "high"])
    #expect(filler.fill("{model}", with: values) == "{effort}")
    #expect(filler.fill("{model}-{effort}", with: values) == "{effort}-high")
  }
  // @use-case:end workers.tokens.a-value-is-inserted-verbatim-and-never-filled-again#unit-tests.a-value-that-contains-a-token-is-inserted-not-filled-again
}
