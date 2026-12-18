import Foundation
import Testing
import TestSupport
@testable import CoworkConfig

/// The file is read only when it is owned by the running user, a regular file
/// reached without a link, mode 0400 or 0600, and not the configuration itself.
@Suite("config.credentials.the-file-is-trusted-or-it-is-not-used")
struct TheFileIsTrustedOrItIsNotUsedTests {
  // @use-case:config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.an-acl-refuses-the-credential-before-any-secret-is-read
  @Test func `an ACL refuses the credential before any secret is read`() throws {
    let stage = try CredentialFileStage()
    try stage.env("KEY=secret-must-not-escape\n")
    try FileACL.grantEveryone(stage.envPath)
    #expect(try FileACL.hasEntries(stage.envPath))
    let refusal = Self.fault(stage.file, stage)
    guard case let .untrusted(path, reason)? = refusal else {
      Issue.record("expected a named untrusted ACL refusal")
      return
    }
    #expect(path == stage.envPath)
    #expect(reason.contains("ACL"))
    #expect(!reason.contains("secret-must-not-escape"))
  }

  // @use-case:end config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.an-acl-refuses-the-credential-before-any-secret-is-read

  // @use-case:config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.0600-and-0400-are-trusted
  @Test(arguments: [0o600, 0o400])
  func `0600 and 0400 are trusted`(mode: Int) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=v\n", mode: mode)
    #expect(try file.value(for: stage.reference("KEY")) == "v")
  }

  // @use-case:end config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.0600-and-0400-are-trusted

  // @use-case:config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.any-other-mode-is-refused-as-untrusted-and-no-value-is-read
  @Test(arguments: [0o700, 0o640, 0o604, 0o666, 0o644, 0o660, 0o500])
  func `any other mode is refused as untrusted and no value is read`(mode: Int) throws {
    let stage = try CredentialFileStage()
    let file = try stage.env("KEY=v\n", mode: mode)
    #expect(throws: CredentialSourceFault.self) { try file.value(for: stage.reference("KEY")) }
    guard case let .untrusted(path, reason)? = Self.fault(file, stage) else {
      Issue.record("expected untrusted")
      return
    }
    #expect(path == stage.envPath)
    #expect(reason.contains("mode"))
  }

  // @use-case:end config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.any-other-mode-is-refused-as-untrusted-and-no-value-is-read

  // @use-case:config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.a-symlink-to-a-good-file-is-refused
  @Test func `a symlink to a good file is refused`() throws {
    let stage = try CredentialFileStage()
    let target = stage.root.url.appendingPathComponent("real.env").path
    try Data("KEY=v\n".utf8).write(to: URL(fileURLWithPath: target))
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target)
    try FileManager.default.createSymbolicLink(atPath: stage.envPath, withDestinationPath: target)
    guard case let .untrusted(_, reason)? = Self.fault(stage.file, stage) else {
      Issue.record("expected untrusted")
      return
    }
    #expect(reason.contains("symlink"))
  }

  // @use-case:end config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.a-symlink-to-a-good-file-is-refused

  // @use-case:config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.a-directory-named-env-is-refused
  @Test func `a directory named .env is refused`() throws {
    let stage = try CredentialFileStage()
    try FileManager.default.createDirectory(
      atPath: stage.envPath,
      withIntermediateDirectories: false,
    )
    guard case let .untrusted(_, reason)? = Self.fault(stage.file, stage) else {
      Issue.record("expected untrusted")
      return
    }
    #expect(reason.contains("regular"))
  }

  // @use-case:end config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.a-directory-named-env-is-refused

  // @use-case:config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.the-configuration-file-itself-is-refused-as-the-credential-file
  @Test func `the configuration file itself is refused as the credential file`() throws {
    let stage = try CredentialFileStage()
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600],
      ofItemAtPath: stage.configurationPath,
    )
    // Point the credential file at the configuration by making .env a hard link to it.
    try FileManager.default.linkItem(atPath: stage.configurationPath, toPath: stage.envPath)
    guard case let .untrusted(_, reason)? = Self.fault(stage.file, stage) else {
      Issue.record("expected untrusted")
      return
    }
    #expect(reason.contains("configuration"))
  }
  // @use-case:end config.credentials.the-file-is-trusted-or-it-is-not-used#unit-tests.the-configuration-file-itself-is-refused-as-the-credential-file
}

// MARK: - Helpers

private extension TheFileIsTrustedOrItIsNotUsedTests {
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
