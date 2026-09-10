//: @use-case:daemon.configuration.an_untrusted_file_is_a_configuration_refusal
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.configuration.an_untrusted_file_is_a_configuration_refusal")
struct AnUntrustedFileIsAConfigurationRefusalTests {
  @Test(arguments: [0o620, 0o602, 0o666])
  func `write access for another account refuses before parsing`(mode: Int) throws {
    let root = try TemporaryRoot()
    try Self.secret.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    #expect(chmod(root.configuration, mode_t(mode)) == 0)
    let fault = #expect(throws: ConfigurationFault.self) {
      try ConfigurationFile(at: root.configuration).read()
    }
    #expect(fault?.path == root.configuration)
    #expect(fault?.reason.contains("writable") == true)
    #expect(fault?.reason.contains("private-sentinel") == false)
  }

  @Test func `a root owned file refuses by ownership before parsing`() throws {
    var status = stat()
    #expect(stat("/private/etc/hosts", &status) == 0)
    #expect(status.st_uid != geteuid())
    let fault = #expect(throws: ConfigurationFault.self) {
      try ConfigurationFile(at: "/private/etc/hosts").read()
    }
    #expect(fault?.path == "/private/etc/hosts")
    #expect(fault?.reason.contains("owned") == true)
  }

  @Test func `an ACL refuses and the last good reader surfaces it`() async throws {
    let root = try TemporaryRoot()
    try Self.valid.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    let reading = LastGood(reading: ConfigurationFile(at: root.configuration))
    try await reading.establish()
    try FileACL.grantEveryone(root.configuration)
    switch await reading.reread() {
    case let .keptLastGood(held, because: reason):
      #expect(held != nil)
      #expect(reason.contains(root.configuration))
      #expect(reason.contains("ACL"))
      #expect(!reason.contains("private-sentinel"))
    case .loaded: Issue.record("ACL-bearing configuration was loaded")
    }
  }

  @Test(arguments: [0o400, 0o600, 0o644])
  func `owner files that others cannot write load`(mode: Int) throws {
    let root = try TemporaryRoot()
    try Self.valid.write(toFile: root.configuration, atomically: true, encoding: .utf8)
    #expect(chmod(root.configuration, mode_t(mode)) == 0)
    #expect(try ConfigurationFile(at: root.configuration).read().clis.keys.contains("c"))
  }
}

private extension AnUntrustedFileIsAConfigurationRefusalTests {
  static let secret = "private-sentinel = 'do not echo unsafe contents'"
  static let valid = """
  schema = 1
  [cli.c]
  approval = "auto"
  executable = "/bin/c"
  args = ["{task}"]
  task_delivery = "argv"
  output = "raw"
  verdict = "exit_code"
  """
}

//: @use-case:end daemon.configuration.an_untrusted_file_is_a_configuration_refusal
