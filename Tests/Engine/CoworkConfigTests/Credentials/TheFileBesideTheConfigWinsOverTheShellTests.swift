//: @use-case:config.credentials.the_file_beside_the_config_wins_over_the_shell
import Testing
import TestSupport
@testable import CoworkConfig

/// When both the shell and the file hold a value, the file's is used, silently,
/// so which shell started cowork never decides which key works.
@Suite("config.credentials.the_file_beside_the_config_wins_over_the_shell")
struct TheFileBesideTheConfigWinsOverTheShellTests {
  @Test func `the file's value answers over the shell's`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=from-file\n")
    let resolved = ResolvedCredentials(file: file, environment: ["KEY": "from-shell"])
    #expect(try resolved.value(for: stage.reference("KEY")) == "from-file")
  }

  @Test func `an empty shell value does not answer; the file does`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=from-file\n")
    let resolved = ResolvedCredentials(file: file, environment: ["KEY": ""])
    #expect(try resolved.value(for: stage.reference("KEY")) == "from-file")
  }

  @Test func `an empty shell value with no file is an absence`() throws {
    let stage = try CredentialFileStage()
    let resolved = ResolvedCredentials(file: stage.file, environment: ["KEY": ""])
    #expect(try resolved.value(for: stage.reference("KEY")) == nil)
  }
}

//: @use-case:end config.credentials.the_file_beside_the_config_wins_over_the_shell
