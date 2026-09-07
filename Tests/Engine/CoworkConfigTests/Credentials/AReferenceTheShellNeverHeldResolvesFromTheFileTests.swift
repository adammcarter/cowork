//: @use-case:config.credentials.a_reference_the_shell_never_held_resolves_from_the_file
import Testing
import TestSupport
@testable import CoworkConfig

/// A reference with no value in cowork's environment resolves from the .env
/// beside the configuration.
@Suite("config.credentials.a_reference_the_shell_never_held_resolves_from_the_file")
struct AReferenceTheShellNeverHeldResolvesFromTheFileTests {
  @Test func `the file answers a reference the shell does not hold`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("NVIDIA_API_KEY=nv-123\n")
    let resolved = ResolvedCredentials(file: file, environment: [:])
    #expect(try resolved.value(for: stage.reference("NVIDIA_API_KEY")) == "nv-123")
  }

  @Test(arguments: [
    "with spaces in it", "\"quoted\"", "a=b=c", "λ 🙂", "trailing space ", " leading", "",
  ])
  func `everything after the first equals sign is the value, exactly`(value: String) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=\(value)\n")
    #expect(try file.value(for: stage.reference("KEY")) == value)
  }

  @Test func `a name the file does not hold is an absence, not a refusal`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("OTHER=x\n")
    #expect(try file.value(for: stage.reference("MISSING")) == nil)
    #expect(try ResolvedCredentials(file: file, environment: [:])
      .value(for: stage.reference("MISSING")) == nil)
  }

  @Test func `the shell still answers when the file does not hold the name`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("OTHER=x\n")
    let resolved = ResolvedCredentials(file: file, environment: ["FROM_SHELL": "s"])
    #expect(try resolved.value(for: stage.reference("FROM_SHELL")) == "s")
  }
}

//: @use-case:end config.credentials.a_reference_the_shell_never_held_resolves_from_the_file
