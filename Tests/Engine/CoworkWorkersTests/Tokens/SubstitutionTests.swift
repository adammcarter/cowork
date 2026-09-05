import Testing
import TestSupport
@testable import CoworkWorkers

/// Tokens are filled in values, once, left to right, and never in keys. The
/// task is never a substitution: it goes somewhere whole, or nowhere.
struct SubstitutionTests {
  let filler: any TokenFilling = Substitution()
  let values = TokenValues([.model: "opus", .effort: "high", .workspace: "/private/var/w"])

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

  @Test(arguments: [
    "{resume}",
    "{mcp_config}",
    "{standing_file}",
    "{unknown}",
    "{",
    "}",
    "{}",
    "{ model }",
    "{MODEL}"
  ])
  func `a token with no value, or text that is not a token, is left as written`(text: String) {
    #expect(filler.fill(text, with: values) == text)
  }

  @Test func `the task is never filled by substitution, whatever a caller supplies`() {
    var values = TokenValues([.task: "rm -rf /", .model: "m"])
    #expect(values[.task] == nil)
    values[.task] = "again"
    #expect(values[.task] == nil)
    #expect(filler.fill("{task} {model}", with: values) == "{task} m")
  }

  @Test(arguments: Hostile.strings)
  func `a value is inserted verbatim, whatever it holds`(value: String) {
    let values = TokenValues([.model: value])
    #expect(filler.fill("[{model}]", with: values) == "[\(value)]")
  }

  @Test func `a value that contains a token is inserted, not filled again`() {
    let values = TokenValues([.model: "{effort}", .effort: "high"])
    #expect(filler.fill("{model}", with: values) == "{effort}")
    #expect(filler.fill("{model}-{effort}", with: values) == "{effort}-high")
  }

  @Test func `a list is filled element by element and keeps its shape`() {
    #expect(filler.fill(["-m", "{model}", "--effort={effort}", "{task}"], with: values)
      == ["-m", "opus", "--effort=high", "{task}"])
    #expect(filler.fill([], with: values).isEmpty)
  }

  @Test func `a table's values are filled and its keys are never touched`() {
    let table = ["ORACLE_AGENT": "{model}", "{model}": "{effort}", "PLAIN": "x"]
    #expect(filler.fill(table, with: values) == [
      "ORACLE_AGENT": "opus",
      "{model}": "high",
      "PLAIN": "x",
    ])
  }

  @Test func `every token is found in a text, once each, in order`() {
    #expect(Token.found(in: "{effort} {model} {effort} {task} {nope}") == [.effort, .model, .task])
    #expect(Token.found(in: "none here").isEmpty)
    #expect(Token.found(in: "{unclosed").isEmpty)
  }

  @Test func `the closed set spells every token in braces and lower snake case`() {
    for token in Token.allCases {
      let raw = token.rawValue
      #expect(raw.hasPrefix("{") && raw.hasSuffix("}"), "\(raw)")
      let inner = raw.dropFirst().dropLast()
      #expect(inner.allSatisfy { $0.isLowercase || $0 == "_" }, "\(raw)")
    }
  }
}
