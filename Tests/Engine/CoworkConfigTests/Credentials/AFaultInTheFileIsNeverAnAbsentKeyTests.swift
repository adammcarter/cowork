//: @use-case:config.credentials.a_fault_in_the_file_is_never_an_absent_key
import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// A missing file is an absence; an untrusted, unreadable or malformed file is
/// a refusal with its own name, so a missing key and a broken file read
/// differently to a person.
@Suite("config.credentials.a_fault_in_the_file_is_never_an_absent_key")
struct AFaultInTheFileIsNeverAnAbsentKeyTests {
  @Test func `the public credential protocol propagates a source fault`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=value\n", mode: 0o644)
    let credentials: any Credentials = ResolvedCredentials(
      file: file,
      environment: ["KEY": "shell"],
    )
    #expect(throws: CredentialSourceFault.self) {
      try Self.lookup(credentials, stage.reference("KEY"))
    }
  }

  @Test func `no file at all is an absence`() throws {
    let stage = try CredentialFileStage()
    #expect(try stage.file.value(for: stage.reference("KEY")) == nil)
  }

  @Test func `an untrusted file is a fault, not an absence`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=v\n", mode: 0o644)
    #expect(throws: CredentialSourceFault.self) { try file.value(for: stage.reference("KEY")) }
  }

  @Test func `a malformed file is a fault even for a name it does not hold`() throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("not an assignment\n")
    #expect(throws: CredentialSourceFault.self) { try file.value(for: stage.reference("OTHER")) }
  }

  @Test func `the resolved chain surfaces a file fault rather than falling through to the shell`(
  ) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=v\n", mode: 0o644)
    let resolved = ResolvedCredentials(file: file, environment: ["KEY": "from-shell"])
    #expect(throws: CredentialSourceFault.self) { try resolved.resolve(stage.reference("KEY")) }
  }

  @Test func `the four outcomes are distinct types`() throws {
    let stage = try CredentialFileStage()
    let absent: String? = try stage.file.value(for: stage.reference("KEY"))
    #expect(absent == nil)
    let untrusted = try stage.env("KEY=v\n", mode: 0o644)
    if case .untrusted? = Self.fault(untrusted, stage) {} else {
      Issue.record("untrusted")
    }
    let malformed = try stage.env("nope\n")
    if case .malformed? = Self.fault(malformed, stage) {} else {
      Issue.record("malformed")
    }
    let large = try stage.env(Data(
      repeating: UInt8(ascii: "x"),
      count: CredentialFile.ceilingBytes + 1,
    ))
    if case .tooLarge? = Self.fault(large, stage) {} else {
      Issue.record("tooLarge")
    }
  }
}

// MARK: - Helpers

private extension AFaultInTheFileIsNeverAnAbsentKeyTests {
  static func lookup(
    _ credentials: any Credentials,
    _ reference: CredentialReference,
  ) throws -> String? {
    try credentials.value(for: reference)
  }

  static func fault(
    _ file: CredentialFile,
    _ stage: CredentialFileStage,
  ) -> CredentialSourceFault? {
    do {
      _ = try file.value(for: stage.reference("KEY"))
      return nil
    } catch {
      return error
    }
  }
}

//: @use-case:end config.credentials.a_fault_in_the_file_is_never_an_absent_key
