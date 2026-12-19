import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// A line is NAME=value with the whole rest of the line as value; comments,
/// blank lines and an export prefix are allowed; one malformed line makes the
/// whole file malformed.
@Suite("config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line")
struct TheGrammarIsNameEqualsValueToTheEndOfTheLineTests {
  // @use-case:config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.comments-blank-lines-and-export-are-allowed-values-keep-spaces-quotes-and-equals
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

  // @use-case:end config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.comments-blank-lines-and-export-are-allowed-values-keep-spaces-quotes-and-equals

  // @use-case:config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.a-line-that-is-not-name-value-is-malformed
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

  // @use-case:end config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.a-line-that-is-not-name-value-is-malformed

  // @use-case:config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.one-malformed-line-anywhere-means-nothing-above-it-resolves-either
  @Test func `one malformed line anywhere means nothing above it resolves either`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("ABOVE=1\nbad line\nBELOW=2\n")
    #expect(throws: CredentialSourceFault.self) { try file.value(for: stage.reference("ABOVE")) }
  }

  // @use-case:end config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.one-malformed-line-anywhere-means-nothing-above-it-resolves-either

  // @use-case:config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.crlf-endings-a-missing-trailing-newline-and-a-bom-are-all-read
  @Test func `CRLF endings, a missing trailing newline and a BOM are all read`() throws {
    let stage = try CredentialFileStage()
    var bytes = Data([0xEF, 0xBB, 0xBF])
    bytes.append(Data("A=1\r\nB=2".utf8))
    let file = try stage.env(bytes)
    #expect(try file.load() == ["A": "1", "B": "2"])
  }

  // @use-case:end config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.crlf-endings-a-missing-trailing-newline-and-a-bom-are-all-read

  // @use-case:config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.a-hostile-value-round-trips-as-itself
  @Test(arguments: Hostile.strings.filter { value in
    !value.utf8.contains { $0 == 0x0A || $0 == 0x0D || $0 == 0 }
  })
  func `a hostile value round-trips as itself`(value: String) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=\(value)\n")
    #expect(try file.value(for: stage.reference("KEY")) == value)
  }
  // @use-case:end config.credentials.the-grammar-is-name-equals-value-to-the-end-of-the-line#unit-tests.a-hostile-value-round-trips-as-itself
}
