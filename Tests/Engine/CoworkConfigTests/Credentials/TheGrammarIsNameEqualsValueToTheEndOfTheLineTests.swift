//: @use-case:config.credentials.the_grammar_is_name_equals_value_to_the_end_of_the_line
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// A line is NAME=value with the whole rest of the line as value; comments,
/// blank lines and an export prefix are allowed; one malformed line makes the
/// whole file malformed.
@Suite("config.credentials.the_grammar_is_name_equals_value_to_the_end_of_the_line")
struct TheGrammarIsNameEqualsValueToTheEndOfTheLineTests {
  @Test func `comments, blank lines and export are allowed; values keep spaces, quotes and equals`(
  ) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("""
    # a comment

      # indented comment
    A=plain
    export B=exported
    C="quoted with spaces"
    D=a=b=c
    E=

    """)
    let entries = try file.load()
    #expect(entries == [
      "A": "plain",
      "B": "exported",
      "C": "\"quoted with spaces\"",
      "D": "a=b=c",
      "E": "",
    ])
  }

  @Test(arguments: [
    "no equals here",
    "lower=case",
    "WITH SPACE=x",
    "1STARTS=x",
    "A-B=x",
    "=novalue",
  ])
  func `a line that is not NAME=value is malformed`(line: String) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("GOOD=1\n\(line)\n")
    #expect(throws: CredentialSourceFault.self) { try file.load() }
  }

  @Test func `one malformed line anywhere means nothing above it resolves either`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("ABOVE=1\nbad line\nBELOW=2\n")
    #expect(throws: CredentialSourceFault.self) { try file.value(for: stage.reference("ABOVE")) }
  }

  @Test func `CRLF endings, a missing trailing newline and a BOM are all read`() throws {
    let stage = try CredentialFileStage()
    var bytes = Data([0xEF, 0xBB, 0xBF])
    bytes.append(Data("A=1\r\nB=2".utf8))
    let file = try stage.env(bytes)
    #expect(try file.load() == ["A": "1", "B": "2"])
  }

  @Test(arguments: Hostile.strings.filter { value in
    !value.utf8.contains { $0 == 0x0A || $0 == 0x0D || $0 == 0 }
  })
  func `a hostile value round-trips as itself`(value: String) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=\(value)\n")
    #expect(try file.value(for: stage.reference("KEY")) == value)
  }

  @Test func `the owner's real file parses`() throws {
    let real = CredentialFile(besides: NSHomeDirectory() + "/.cowork/config.toml")
    let entries = try real.load()
    #expect(entries?.keys.contains("NVIDIA_API_KEY") == true)
  }
}

//: @use-case:end config.credentials.the_grammar_is_name_equals_value_to_the_end_of_the_line
