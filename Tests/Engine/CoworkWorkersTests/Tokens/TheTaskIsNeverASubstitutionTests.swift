//: @use-case:workers.tokens.the_task_is_never_a_substitution
import Testing
import TestSupport
@testable import CoworkWorkers

/// Tokens are filled in values, once, left to right, and never in keys. The
/// task is never a substitution: it goes somewhere whole, or nowhere.
@Suite("workers.tokens.the_task_is_never_a_substitution")
struct TheTaskIsNeverASubstitutionTests {
  let filler: any TokenFilling = Substitution()
  let values = TokenValues([.model: "opus", .effort: "high", .workspace: "/private/var/w"])

  @Test func `the task is never filled by substitution, whatever a caller supplies`() {
    var values = TokenValues([.task: "rm -rf /", .model: "m"])
    #expect(values[.task] == nil)
    values[.task] = "again"
    #expect(values[.task] == nil)
    #expect(filler.fill("{task} {model}", with: values) == "{task} m")
  }
}

//: @use-case:end workers.tokens.the_task_is_never_a_substitution
